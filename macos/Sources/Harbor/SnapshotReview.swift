import AppKit
import HarborKit

@MainActor final class SnapshotReview: NSObject {
    let plan: SnapshotPlan
    let store: SnapshotStore
    let title = vLabel("",bold:true)
    let scroll = NSScrollView()
    let text = NSTextView()
    let selector = NSPopUpButton()
    let useSource = NSButton(checkboxWithTitle:L("此段使用来源"),target:nil,action:nil)
    let combine = NSButton(checkboxWithTitle:L("逐段合并"),target:nil,action:nil)
    let controls = NSStackView()
    var checks = [String:NSButton]()
    private var decisions = [String:Set<Int>]()
    private var active: String?
    private var merge: SnapshotText?
    private var indexes = [Int]()
    private var originalTitles = [String:String]()

    init(plan: SnapshotPlan, store: SnapshotStore) {
        self.plan = plan
        self.store = store
        super.init()
        title.lineBreakMode = .byTruncatingMiddle
        title.maximumNumberOfLines = 1
        text.isEditable = false
        text.isSelectable = true
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainerInset = NSSize(width:6,height:6)
        text.setAccessibilityIdentifier("snapshot-diff")
        scroll.hasVerticalScroller = true
        scroll.documentView = text
        scroll.heightAnchor.constraint(equalToConstant:186).isActive = true
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.distribution = .fill
        for control in [combine,selector,useSource] as [NSControl] {
            controls.addArrangedSubview(control)
            control.target = self
        }
        controls.addArrangedSubview(NSView())
        combine.action = #selector(toggle)
        combine.setAccessibilityIdentifier("snapshot-combine")
        selector.action = #selector(select)
        selector.setAccessibilityIdentifier("snapshot-region")
        useSource.action = #selector(choose)
        useSource.setAccessibilityIdentifier("snapshot-source")
        clearControls()
    }

    private func clearControls() {
        merge = nil
        indexes.removeAll()
        selector.removeAllItems()
        for control in [combine,useSource,selector] as [NSControl] { control.isHidden = true }
    }

    func show(_ path: String) {
        active = path
        clearControls()
        title.stringValue = path
        title.toolTip = path
        let old = plan.target[path]
        let conflict = plan.conflicts.contains(path)
        let next = conflict ? plan.source[path] : plan.proposed[path]
        do {
            if conflict, let base = plan.base[path], let a = base.digest, let b = next?.digest,
               let c = old?.digest, let next, let old,
               next.mode == old.mode || next.mode == base.mode || old.mode == base.mode,
               let model = try SnapshotText(base:store.read(a),source:store.read(b),target:store.read(c)) {
                merge = model
                indexes = model.regions.indices.filter { model.regions[$0].conflict }
                if !indexes.isEmpty {
                    for (n,i) in indexes.enumerated() {
                        selector.addItem(withTitle:String(format:L("冲突 %d · 基线第 %d 行"),n+1,model.regions[i].range.lowerBound+1))
                    }
                    combine.isHidden = false
                    combine.state = decisions[path] == nil ? .off : .on
                    select()
                    return
                }
            }
            let before = try old?.digest.map { try store.read($0) } ?? Data()
            let after = try next?.digest.map { try store.read($0) } ?? Data()
            let summary = NSMutableAttributedString()
            func describe(_ entry: SnapshotEntry?,_ bytes: Data) -> String {
                guard let entry else { return "∅" }
                return String(format:"%04o",entry.mode) + (entry.directory ? "  /" : "  \(bytes.count) B")
            }
            add(describe(old,before)+"  →  "+describe(next,after)+"\n",to:summary)
            if before != after {
                if let left = SnapshotText.lines(before), let right = SnapshotText.lines(after),
                   let edits = SnapshotText.edits(left,right) {
                    var shift = 0
                    for edit in edits {
                        add("@@ -\(edit.range.lowerBound+1),\(edit.range.count) +\(edit.range.lowerBound+shift+1),\(edit.lines.count) @@\n",to:summary,color:.secondaryLabelColor)
                        lines(Array(left[edit.range]),prefix:"−",start:edit.range.lowerBound,to:summary)
                        lines(edit.lines,prefix:"+",start:edit.range.lowerBound+shift,to:summary)
                        shift += edit.lines.count-edit.range.count
                    }
                } else {
                    add(L("二进制或大型差异，仅显示摘要")+"\n",to:summary)
                    add((old?.digest ?? "∅")+"\n"+(next?.digest ?? "∅"),to:summary)
                }
            }
            display(summary)
        } catch { text.string = L("读取快照失败") }
    }

    private func add(_ value:String,to output:NSMutableAttributedString,color:NSColor = .labelColor) {
        output.append(NSAttributedString(string:value,attributes:[.foregroundColor:color,
            .font:NSFont.monospacedSystemFont(ofSize:12,weight:.regular)]))
    }
    private func lines(_ data:[Data],prefix:String,start:Int,to output:NSMutableAttributedString) {
        for (i,line) in data.enumerated() {
            let content = String(decoding:line,as:UTF8.self)
            let ending = line.last == 10 ? "" : "  ∅\n"
            add("\(prefix) \(start+i+1)  "+content+ending,to:output,color:prefix == "+" ? .systemGreen : .systemRed)
        }
    }
    private func display(_ content:NSAttributedString) {
        text.textStorage?.setAttributedString(content)
        text.scrollRangeToVisible(NSRange(location:0,length:0))
    }

    @objc private func select() {
        guard let path = active, let model = merge, indexes.indices.contains(selector.indexOfSelectedItem) else { return }
        let index = indexes[selector.indexOfSelectedItem], region = model.regions[index]
        selector.isHidden = false
        useSource.isHidden = false
        useSource.isEnabled = decisions[path] != nil
        useSource.state = decisions[path]?.contains(index) == true ? .on : .off
        let output = NSMutableAttributedString()
        for (name,content,prefix) in [(L("目标版本"),region.target,"−"),(L("来源版本"),region.source,"+")] {
            add(name+"\n",to:output)
            if content.isEmpty { add("∅\n",to:output) }
            lines(content,prefix:prefix,start:region.range.lowerBound,to:output)
        }
        display(output)
    }

    @objc private func toggle() {
        guard let path = active, let check = checks[path] else { return }
        let enabled = combine.state == .on
        originalTitles[path] = originalTitles[path] ?? check.title
        if enabled { decisions[path] = [] } else { decisions[path] = nil }
        check.isEnabled = !enabled
        check.state = enabled ? .on : .off
        check.title = enabled ? L("逐段合并")+"   "+path : originalTitles[path] ?? path
        select()
    }

    @objc private func choose() {
        guard let path = active, decisions[path] != nil, indexes.indices.contains(selector.indexOfSelectedItem) else { return }
        let i = indexes[selector.indexOfSelectedItem]
        if useSource.state == .on { decisions[path]?.insert(i) } else { decisions[path]?.remove(i) }
        select()
    }

    func selection() throws -> SnapshotPlan {
        var result = plan
        for (path,check) in checks {
            if let choices = decisions[path], let base = plan.base[path], let source = plan.source[path],
               let target = plan.target[path], let a = base.digest, let b = source.digest, let c = target.digest {
                guard let model = try SnapshotText(base:store.read(a),source:store.read(b),target:store.read(c))
                else { throw SnapshotFailure.damaged }
                let mode = source.mode == base.mode ? target.mode : source.mode
                result.proposed[path] = .init(digest:try store.save(model.resolved(usingSource:choices)),mode:mode)
            } else if check.state != .on { result.proposed[path] = plan.target[path] }
            else if plan.conflicts.contains(path) { result.proposed[path] = plan.source[path] }
            result.conflicts.remove(path)
        }
        return result
    }
}
