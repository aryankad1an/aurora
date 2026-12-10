import SwiftUI

/// Placeholders as they're seen: a small coloured capsule with a plain name,
/// in the line of the text it fills. The braces are only how a template is
/// kept; nothing on screen shows them.
enum PlaceholderChip {
    /// Theirs, mine, and the line about their company each have a colour.
    static func tint(_ placeholder: MailPlaceholder) -> Color {
        switch placeholder {
        case .receiverName, .receiverPosition, .receiverCompany: .clay
        case .companyPersonalised: .olive
        default: .slate
        }
    }

    /// How far below the baseline it hangs, in text of `font`.
    static func drop(_ font: UIFont) -> CGFloat { (font.descender - 1).rounded() }

    private static let drawn = NSCache<NSString, UIImage>()

    /// The capsule, as tall as a line of `font`, so it doesn't push lines apart.
    static func image(_ placeholder: MailPlaceholder, font: UIFont, tint: Color? = nil) -> UIImage {
        let tint = UIColor(tint ?? Self.tint(placeholder))
            .resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        let key = "\(placeholder.rawValue) \(font.pointSize) \(tint)" as NSString
        if let image = drawn.object(forKey: key) { return image }

        let label = NSAttributedString(string: placeholder.shortLabel, attributes: [
            .font: UIFont.systemFont(ofSize: font.pointSize * 0.84, weight: .medium),
            .foregroundColor: tint,
        ])
        let text = label.size()
        let padding = font.pointSize * 0.45
        // A hair of space either side keeps it off the words it's between.
        let margin: CGFloat = 1.5
        let height = (font.ascender - font.descender + 2).rounded(.up)
        let size = CGSize(width: (text.width + (padding + margin) * 2).rounded(.up), height: height)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            let capsule = CGRect(origin: .zero, size: size).insetBy(dx: margin, dy: 0.5)
            tint.withAlphaComponent(0.2).setFill()
            UIBezierPath(roundedRect: capsule, cornerRadius: capsule.height / 2).fill()
            label.draw(at: CGPoint(x: margin + padding, y: (height - text.height) / 2))
        }.withRenderingMode(.alwaysOriginal)
        drawn.setObject(image, forKey: key)
        return image
    }
}

/// Text with its placeholders as chips, for reading.
struct ChipText: View {
    private let text: AttributedString
    private let style: UIFont.TextStyle
    private let weight: Font.Weight
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ text: String, style: UIFont.TextStyle = .body, weight: Font.Weight = .regular) {
        self.init(AttributedString(text), style: style, weight: weight)
    }

    init(_ text: AttributedString, style: UIFont.TextStyle = .body, weight: Font.Weight = .regular) {
        self.text = text
        self.style = style
        self.weight = weight
    }

    var body: some View {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let size = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).pointSize
        var line = Text("")
        var at = text.startIndex
        for piece in MailPlaceholder.pieces(of: String(text.characters)) {
            switch piece {
            case .text(let words):
                let end = text.index(at, offsetByCharacters: words.count)
                line = Text("\(line)\(Text(AttributedString(text[at..<end])))")
                at = end
            case .placeholder(let placeholder):
                let end = text.index(at, offsetByCharacters: placeholder.token.count)
                let run = text[at..<end].runs.first
                // In a comparison: struck out, or put in.
                let tint: Color? = run?.strikethroughStyle != nil ? .danger : run?.backgroundColor != nil ? .olive : nil
                // Held together on one line, with room for the capsule's ends.
                let name = "\u{2009}\u{00A0}" + placeholder.shortLabel.replacingOccurrences(of: " ", with: "\u{00A0}")
                    + "\u{00A0}\u{2009}"
                let chip = Text(name)
                    .font(.system(size: size * 0.86, weight: .medium))
                    .foregroundStyle(tint ?? PlaceholderChip.tint(placeholder))
                    .strikethrough(run?.strikethroughStyle != nil)
                    .customAttribute(ChipMark(tint: tint ?? PlaceholderChip.tint(placeholder)))
                line = Text("\(line)\(chip)")
                at = end
            }
        }
        return line
            .font(.system(size: size, weight: weight))
            .textRenderer(ChipRenderer())
            .accessibilityLabel(MailPlaceholder.worded(String(text.characters)))
    }
}

private struct ChipMark: TextAttribute {
    let tint: Color
}

/// Sets the words, with a capsule behind each placeholder.
private struct ChipRenderer: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                if let mark = run[ChipMark.self] {
                    let bounds = run.typographicBounds.rect.insetBy(dx: 1, dy: -1.5)
                    context.fill(Path(roundedRect: bounds, cornerRadius: bounds.height / 2),
                                 with: .color(mark.tint.opacity(0.2)))
                }
                context.draw(run)
            }
        }
    }
}

// MARK: - Writing

/// The two parts of a template a placeholder can go in.
enum TemplatePart: Hashable { case subject, content }

/// Puts placeholders into whichever field was last written in.
final class TemplateTypist {
    fileprivate weak var view: TemplateTextView?

    func insert(_ placeholder: MailPlaceholder) { view?.insert(placeholder) }
}

/// A field to write a template in. What's typed is kept as text with its
/// placeholders in braces; on screen they're chips, each a single character
/// to the caret: one tap of delete takes the whole of it.
struct TemplateField: UIViewRepresentable {
    let part: TemplatePart
    @Binding var text: String
    @Binding var focus: TemplatePart?
    let typist: TemplateTypist
    /// The most lines it grows to before it scrolls. Nil fills the room it has.
    var maxLines: Int?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> TemplateTextView {
        let view = TemplateTextView()
        view.weight = part == .subject ? .medium : .regular
        view.isOneLine = part == .subject
        view.delegate = context.coordinator
        view.write(text)
        view.onChange = { [coordinator = context.coordinator] in coordinator.changed($0) }
        view.accessibilityLabel = part == .subject ? "Subject" : "Message"
        return view
    }

    func updateUIView(_ view: TemplateTextView, context: Context) {
        context.coordinator.field = self
        if view.template != text { view.write(text) }
        guard view.isFirstResponder != (focus == part) else { return }
        // After this update: taking the keyboard reports back.
        DispatchQueue.main.async {
            let wants = context.coordinator.field.focus == part
            if wants, !view.isFirstResponder { view.becomeFirstResponder() }
            if !wants, view.isFirstResponder { view.resignFirstResponder() }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: TemplateTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 300
        guard let maxLines else { return CGSize(width: width, height: proposal.height ?? 300) }
        let full = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: min(full, view.height(lines: maxLines)))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var field: TemplateField

        init(_ field: TemplateField) { self.field = field }

        func changed(_ view: TemplateTextView) {
            let now = view.template
            if field.text != now { field.text = now }
        }

        func textViewDidChange(_ view: UITextView) {
            guard let view = view as? TemplateTextView else { return }
            view.tidy()
            changed(view)
        }

        func textViewDidBeginEditing(_ view: UITextView) {
            field.typist.view = view as? TemplateTextView
            field.focus = field.part
        }

        func textViewDidEndEditing(_ view: UITextView) {
            if field.focus == field.part { field.focus = nil }
        }

        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard let view = view as? TemplateTextView else { return true }
            if view.isOneLine, text == "\n" {
                field.focus = .content
                return false
            }
            // Never in the likeness of a chip it's typed beside.
            view.typingAttributes = view.plain
            return true
        }
    }
}

/// A placeholder in a `TemplateTextView`.
private final class ChipAttachment: NSTextAttachment {
    let placeholder: MailPlaceholder

    init(_ placeholder: MailPlaceholder, font: UIFont) {
        self.placeholder = placeholder
        super.init(data: nil, ofType: nil)
        let image = PlaceholderChip.image(placeholder, font: font)
        self.image = image
        bounds = CGRect(origin: CGPoint(x: 0, y: PlaceholderChip.drop(font)), size: image.size)
        accessibilityLabel = placeholder.shortLabel
    }

    required init?(coder: NSCoder) { fatalError("not from a nib") }
}

final class TemplateTextView: UITextView {
    var weight = UIFont.Weight.regular
    var isOneLine = false
    var onChange: (TemplateTextView) -> Void = { _ in }

    init() {
        super.init(frame: .zero, textContainer: nil)
        backgroundColor = .clear
        tintColor = UIColor(Color.clay)
        textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        textContainer.lineFragmentPadding = 0
        alwaysBounceVertical = false
        writingToolsBehavior = .none
        // Dragged, a chip would go as a picture.
        textDragInteraction?.isEnabled = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: TemplateTextView, _) in
            view.write(view.template)
        }
    }

    required init?(coder: NSCoder) { fatalError("not from a nib") }

    private var face: UIFont {
        .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection).pointSize,
                    weight: weight)
    }

    /// How the words are set.
    var plain: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        return [.font: face, .foregroundColor: UIColor(Color.ink), .paragraphStyle: paragraph]
    }

    func height(lines: Int) -> CGFloat {
        textContainerInset.top + textContainerInset.bottom + (face.lineHeight + 4) * CGFloat(lines)
    }

    // MARK: Text

    /// What's written, its placeholders in braces.
    var template: String { template(in: NSRange(location: 0, length: textStorage.length)) }

    private func template(in range: NSRange) -> String {
        var out = ""
        textStorage.enumerateAttribute(.attachment, in: range) { value, range, _ in
            if let chip = value as? ChipAttachment {
                // Two of the same, side by side, can come as one run.
                out += String(repeating: chip.placeholder.token, count: range.length)
            } else {
                out += (textStorage.string as NSString).substring(with: range)
            }
        }
        return out
    }

    func write(_ template: String) {
        textStorage.setAttributedString(chipped(template))
        undoManager?.removeAllActions(withTarget: self)
        typingAttributes = plain
        colourStrays()
    }

    private func chip(_ placeholder: MailPlaceholder) -> NSAttributedString {
        let chip = NSMutableAttributedString(attachment: ChipAttachment(placeholder, font: face))
        chip.addAttributes(plain, range: NSRange(location: 0, length: chip.length))
        return chip
    }

    private func chipped(_ template: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for piece in MailPlaceholder.pieces(of: template) {
            switch piece {
            case .text(let words): out.append(NSAttributedString(string: words, attributes: plain))
            case .placeholder(let placeholder): out.append(chip(placeholder))
            }
        }
        return out
    }

    // MARK: Editing

    func insert(_ placeholder: MailPlaceholder) {
        let at = selectedRange
        let words = NSMutableAttributedString(attributedString: chip(placeholder))
        // Straight after a word or another chip, a space first.
        if at.location > 0,
           let before = (textStorage.string as NSString).substring(to: at.location).last, before.isLetter || before.isNumber || before == "\u{FFFC}" {
            words.insert(NSAttributedString(string: " ", attributes: plain), at: 0)
        }
        replace(at, with: words)
    }

    private func replace(_ range: NSRange, with words: NSAttributedString) {
        edit {
            textStorage.replaceCharacters(in: range, with: words)
            selectedRange = NSRange(location: range.location + words.length, length: 0)
        }
        scrollRangeToVisible(selectedRange)
    }

    /// Makes a change that can be undone.
    private func edit(_ change: () -> Void) {
        let before = NSAttributedString(attributedString: textStorage)
        let caret = selectedRange
        change()
        undoManager?.registerUndo(withTarget: self) { view in
            view.edit {
                view.textStorage.setAttributedString(before)
                view.selectedRange = caret
            }
        }
        typingAttributes = plain
        onChange(self)
    }

    /// After typing: a placeholder written out in full becomes its chip.
    func tidy() {
        guard markedTextRange == nil else { return }
        let string = textStorage.string as NSString
        if string.range(of: "{").location != NSNotFound {
            var found: [(NSRange, MailPlaceholder)] = []
            for match in TemplateDiagnostics.bracedRun.matches(in: string as String, range: NSRange(location: 0, length: string.length)) {
                if let placeholder = MailPlaceholder(rawValue: string.substring(with: match.range)) {
                    found.append((match.range, placeholder))
                }
            }
            if !found.isEmpty {
                var caret = selectedRange.location
                edit {
                    for (range, placeholder) in found.reversed() {
                        textStorage.replaceCharacters(in: range, with: chip(placeholder))
                        if caret >= NSMaxRange(range) { caret -= range.length - 1 }
                    }
                    selectedRange = NSRange(location: min(caret, textStorage.length), length: 0)
                }
            }
        }
        colourStrays()
    }

    /// Anything left in braces isn't a placeholder, and would be sent as it is.
    private func colourStrays() {
        let all = NSRange(location: 0, length: textStorage.length)
        let strays = TemplateDiagnostics.bracedRun.matches(in: textStorage.string, range: all).map(\.range)
        var wasMarked = false
        let danger = UIColor(Color.danger)
        textStorage.enumerateAttribute(.backgroundColor, in: all) { value, _, _ in if value != nil { wasMarked = true } }
        guard wasMarked || !strays.isEmpty else { return }
        textStorage.beginEditing()
        textStorage.removeAttribute(.backgroundColor, range: all)
        textStorage.addAttribute(.foregroundColor, value: UIColor(Color.ink), range: all)
        for range in strays {
            textStorage.addAttributes([.foregroundColor: danger, .backgroundColor: danger.withAlphaComponent(0.18)], range: range)
        }
        textStorage.endEditing()
    }

    // MARK: Copy and paste

    override func copy(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        UIPasteboard.general.string = template(in: selectedRange)
    }

    override func cut(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        copy(sender)
        replace(selectedRange, with: NSAttributedString())
    }

    override func paste(_ sender: Any?) {
        guard var pasted = UIPasteboard.general.string else { return }
        if isOneLine { pasted = pasted.replacingOccurrences(of: "\n", with: " ") }
        replace(selectedRange, with: chipped(pasted))
        tidy()
    }

    // MARK: Layout

    private var laidOutHeight: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        // The keyboard coming up takes room: the caret stays in sight.
        if bounds.height < laidOutHeight, isFirstResponder { scrollRangeToVisible(selectedRange) }
        laidOutHeight = bounds.height
    }
}
