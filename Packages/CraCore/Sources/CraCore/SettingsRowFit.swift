import Foundation

/// One shown Settings row as measured, in points: its picture (nil for a row without one), its name and description
/// together, the description in lines, and the control on its right.
public struct SettingsRowSize: Equatable, Sendable {
    public var title: String
    public var picture: Double?
    public var text: Double
    public var detailLines: Int
    public var control: Double

    public init(title: String, picture: Double?, text: Double, detailLines: Int, control: Double) {
        self.title = title
        self.picture = picture
        self.text = text
        self.detailLines = detailLines
        self.control = control
    }
}

/// Settings rows say what they do in a few words and leave no empty room round their picture (X DM to Victor,
/// 18 Dec 2026: Design ▸ Sidebar ▸ Tab size was "super off, lots of dead space, and lots of text"). Tab size's
/// description took eight lines beside a picture 62 pt tall, so the picture floated in a row twice its height.
public enum SettingsRowFit {
    /// The most lines a description takes beside a picture (Victor: "make them all very short and precise").
    public static let linesBesidePicture = 2
    /// The most lines a description takes in a row without a picture, which is wider.
    public static let linesWithoutPicture = 1

    /// What doesn't fit: "<row>: 8 lines of text, at most 2", "<row>: text 110 pt beside a 62 pt picture",
    /// "<row>: control 78 pt beside a 62 pt picture". Sorted; empty when every row fits.
    public static func problems(in rows: [SettingsRowSize]) -> [String] {
        var found: [String] = []
        for row in rows {
            let most = row.picture == nil ? linesWithoutPicture : linesBesidePicture
            if row.detailLines > most {
                found.append("\(row.title): \(row.detailLines) lines of text, at most \(most)")
            }
            guard let picture = row.picture else { continue }
            // A point either way is rounding, not room left over.
            if row.text.rounded() > picture.rounded() + 1 {
                found.append("\(row.title): text \(Int(row.text.rounded())) pt beside a \(Int(picture.rounded())) pt picture")
            }
            if row.control.rounded() > picture.rounded() + 1 {
                found.append("\(row.title): control \(Int(row.control.rounded())) pt beside a \(Int(picture.rounded())) pt picture")
            }
        }
        return found.sorted()
    }
}
