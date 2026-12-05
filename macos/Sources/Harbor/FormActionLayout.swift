import Foundation

/// Shared geometry for a field followed by a small group of inline actions.
enum FormActionLayout {
    struct Result {
        let input: CGRect
        let actions: [CGRect]
        let height: CGFloat
    }
    static func layout(width: CGFloat, inputHeight: CGFloat, actions: [CGSize]) -> Result {
        let width = max(0, width), gap: CGFloat = 8
        let actionWidth = actions.reduce(0) { $0 + $1.width } + CGFloat(max(0, actions.count-1))*gap
        let actionHeight = actions.map(\.height).max() ?? 0
        // Retain a usable popup/text field instead of squeezing it to its arrow.
        let stacked = !actions.isEmpty && width-actionWidth-gap < 96
        let rowHeight = max(inputHeight, actionHeight)
        let input = CGRect(x: 0, y: stacked ? 0 : (rowHeight-inputHeight)/2,
            width: actions.isEmpty || stacked ? width : width-actionWidth-gap, height: inputHeight)
        var x = max(0, width-actionWidth)
        let frames = actions.map { size -> CGRect in
            let rect = CGRect(x: x, y: stacked ? inputHeight+gap+(actionHeight-size.height)/2
                : (rowHeight-size.height)/2, width: size.width, height: size.height)
            x += size.width+gap
            return rect
        }
        return Result(input: input, actions: frames,
            height: stacked ? inputHeight+gap+actionHeight : rowHeight)
    }
}
