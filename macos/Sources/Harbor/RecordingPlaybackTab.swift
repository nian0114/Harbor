import AppKit
import HarborKit
import CHarbor

private final class RecordingGeneration {
    private let lock=NSLock();private var value:UInt64=0
    func next() -> UInt64 { lock.lock();defer { lock.unlock() };value &+= 1;return value }
    func matches(_ expected:UInt64) -> Bool { lock.lock();defer { lock.unlock() };return value==expected }
}

/// A playback has no Session or input transport. Its external VT emits neither
/// notifications nor clipboard writes; seeking builds a replacement offscreen.
final class RecordingPlaybackTab: TermTab {
    private let worker=DispatchQueue(label:"dev.harbor.recording.playback",qos:.userInitiated)
    private let generation=RecordingGeneration()
    private var document:TerminalRecordingFile?,state:TerminalRecordingFile.State?
    private var timer:Timer?,killed=false,inflight=false,playing=false
    private var position=Double(0),anchorPosition=Double(0),anchorTime=Double(0),speed=Double(1)
    private let play=HBtn(L("播放"),style:.gray,sm:true)
    private let back=HBtn("−10s",style:.ghost,sm:true),forward=HBtn("+10s",style:.ghost,sm:true)
    private let rate=NSPopUpButton(),timeline=NSSlider(),clock=NSTextField(labelWithString:"00:00 / 00:00")
    private let notice=NSTextField(labelWithString:L("正在读取录制…"))
    private var viewport:ShareTerminalViewport!
    override var running:Bool { false }
    override var onlineCount:Int { 0 }
    override var wakeReconnectable:Bool { false }
    override var sessionListDetail:String { L("录制回放 · 只读") }
    override var sessionListState:SessionListState { document == nil ? .connecting : .ready }
    override func startSession() {}
    override func restart() { seek(0,resume:false) }
    override func wsClone() -> TermTab? { nil }
    override func wsReconnect() { seek(0,resume:false) }
    override func disconnect() {}
    init(url:URL) {
        super.init(title:url.lastPathComponent,view:NSView());iconName="terminal";statusDot=Theme.dotPend
        let terminal=TerminalView();terminal.extWritable=false;term=terminal
        terminal.onDeadInput={ [weak self] _ in guard let self else { return };OperationFeedback.info(L("录制回放只读，输入不会发送到任何终端"),in:self.view) }
        viewport=ShareTerminalViewport(terminal:terminal);viewport.translatesAutoresizingMaskIntoConstraints=false
        [play,back,forward].forEach { $0.constrainToContent() }
        play.onTap={ [weak self] in self?.toggle() };back.onTap={ [weak self] in guard let self else { return };self.seek(max(0,self.position-10000),resume:self.playing) }
        forward.onTap={ [weak self] in guard let self else { return };self.seek(self.position+10000,resume:self.playing) }
        rate.addItems(withTitles:["0.5×","1×","2×","4×"]);rate.selectItem(at:1);rate.target=self;rate.action=#selector(speedChanged)
        rate.setAccessibilityLabel(L("播放速度"));rate.setAccessibilityIdentifier("recording-speed")
        timeline.minValue=0;timeline.maxValue=1;timeline.isContinuous=false;timeline.target=self;timeline.action=#selector(scrub)
        timeline.setAccessibilityLabel(L("回放进度"));timeline.setAccessibilityIdentifier("recording-timeline")
        clock.font = .monospacedDigitSystemFont(ofSize:11,weight:.regular);clock.hbText="text2"
        notice.font = .systemFont(ofSize:11);notice.hbText="text3";notice.lineBreakMode = .byTruncatingMiddle
        let controls=NSStackView(views:[play,back,forward,rate,clock,timeline]);controls.spacing=8
        let bar=NSStackView(views:[controls,notice]);bar.orientation = .vertical;bar.alignment = .leading;bar.spacing=5
        bar.translatesAutoresizingMaskIntoConstraints=false;view.addSubview(bar);view.addSubview(viewport)
        NSLayoutConstraint.activate([bar.topAnchor.constraint(equalTo:view.topAnchor,constant:8),bar.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:12),bar.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-12),
            controls.widthAnchor.constraint(equalTo:bar.widthAnchor),notice.widthAnchor.constraint(equalTo:bar.widthAnchor),timeline.widthAnchor.constraint(greaterThanOrEqualToConstant:100),
            viewport.topAnchor.constraint(equalTo:bar.bottomAnchor,constant:8),viewport.leadingAnchor.constraint(equalTo:view.leadingAnchor),viewport.trailingAnchor.constraint(equalTo:view.trailingAnchor),viewport.bottomAnchor.constraint(equalTo:view.bottomAnchor)])
        setControls(false)
        let token=generation.next(),guardToken=generation
        worker.async { [weak self] in
            do {
                let file=try TerminalRecordingFile(url:url)
                DispatchQueue.main.async { [weak self] in
                    guard let self,!self.killed,guardToken.matches(token) else { return }
                    self.document=file;self.timeline.maxValue=max(1,Double(file.duration));self.statusDot=Theme.dotOk
                    self.notice.stringValue=file.complete ? L("录制回放 · 只读") : L("录制未完整结束，正在回放已保存的有效部分")
                    self.notice.toolTip=url.path;self.setControls(true);self.seek(0,resume:false)
                    self.timer=Timer.scheduledTimer(withTimeInterval:1.0/30,repeats:true) { [weak self] _ in self?.tick() }
                    self.onChange?()
                }
            } catch { DispatchQueue.main.async { [weak self] in self?.failed(error) } }
        }
    }
    private func setControls(_ enabled:Bool) { [play,back,forward].forEach { $0.isEnabled=enabled };rate.isEnabled=enabled;timeline.isEnabled=enabled }
    private func failed(_ error:Error) {
        guard !killed else { return };playing=false;statusDot=Theme.dotErr;setControls(false)
        notice.stringValue=L("无法回放录制文件")+" · "+String(describing:error);notice.toolTip=notice.stringValue;play.titleText=L("播放");onChange?()
    }
    private func seek(_ milliseconds:Double,resume:Bool) {
        guard let document,!killed else { return }
        playing=false;position=min(max(0,milliseconds),Double(document.duration));updateClock();play.titleText=L("播放")
        let target=UInt64(position),token=generation.next(),guardToken=generation;inflight=true
        worker.async { [weak self] in
            do {
                let replacement=try document.newState();try document.advance(replacement,to:target,cancelled:{ !guardToken.matches(token) })
                DispatchQueue.main.async { [weak self] in
                    guard let self,!self.killed,guardToken.matches(token) else { return }
                    let previous=self.state;self.term?.clearSelection();self.term?.extVt=replacement.vt;self.state=replacement
                    withExtendedLifetime(previous) {} // old VT stays alive until the view has swapped
                    self.inflight=false;self.fitGrid();self.term?.poke();if resume { self.beginPlaying() }
                }
            } catch TerminalRecordingFile.Failure.cancelled { }
            catch { DispatchQueue.main.async { [weak self] in if guardToken.matches(token) { self?.inflight=false;self?.failed(error) } } }
        }
    }
    private func beginPlaying() { guard !killed else { return };playing=true;anchorPosition=position;anchorTime=ProcessInfo.processInfo.systemUptime;play.titleText=L("暂停") }
    private func toggle() {
        if playing { playing=false;play.titleText=L("播放") }
        else if let document,position>=Double(document.duration) { seek(0,resume:true) }
        else { beginPlaying() }
    }
    @objc private func scrub() { seek(timeline.doubleValue,resume:playing) }
    @objc private func speedChanged() { let resume=playing;playing=false;speed=[0.5,1,2,4][max(0,rate.indexOfSelectedItem)];if resume { beginPlaying() } }
    private func tick() {
        fitGrid()
        guard playing,!inflight,let document,let state,!killed else { return }
        position=min(Double(document.duration),anchorPosition+(ProcessInfo.processInfo.systemUptime-anchorTime)*1000*speed);updateClock()
        let target=UInt64(position),token=generation.next(),guardToken=generation;inflight=true
        worker.async { [weak self] in
            do {
                let changed=try document.advance(state,to:target,cancelled:{ !guardToken.matches(token) })
                DispatchQueue.main.async { [weak self] in
                    guard let self,!self.killed,guardToken.matches(token) else { return };self.inflight=false
                    if changed { self.fitGrid();self.term?.poke() }
                    if target>=document.duration { self.playing=false;self.play.titleText=L("播放") }
                }
            } catch TerminalRecordingFile.Failure.cancelled { }
            catch { DispatchQueue.main.async { [weak self] in if guardToken.matches(token) { self?.inflight=false;self?.failed(error) } } }
        }
    }
    private func updateClock() {
        func time(_ value:Double) -> String { let seconds=Int(value/1000);return String(format:"%02d:%02d",seconds/60,seconds%60) }
        clock.stringValue=time(position)+" / "+time(Double(document?.duration ?? 0));timeline.doubleValue=position
    }
    private func fitGrid() {
        guard let state,let term else { return };var rows:Int32=24,cols:Int32=80;hb_vt_size(state.vt,&rows,&cols)
        let cell=term.cellSizePx();let size=NSSize(width:CGFloat(cols)*cell.width+term.padX*2,height:CGFloat(rows)*cell.height+term.padY*2)
        if viewport.terminalSize != size { viewport.terminalSize=size }
    }
    override func kill() { killed=true;_ = generation.next();timer?.invalidate();timer=nil;term?.extVt=nil;state=nil;document=nil;super.kill() }
}
