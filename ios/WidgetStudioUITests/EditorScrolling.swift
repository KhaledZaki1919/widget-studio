import XCTest

extension XCTestCase {
    /// Brings a row of the editor into reach with short, slow drags on the form, down and then back up. The picture above the form
    /// stays where it is, so a swipe over the middle of the screen can start outside the form, and a fling can pass a row. The drags
    /// run along the margin beside the rows: started on one, they could open its menu. `down`: how many go down first.
    @MainActor
    func scrollEditor(to element: XCUIElement, in app: XCUIApplication, down count: Int = 6) {
        let add = app.descendants(matching: .any).matching(identifier: "ax.editor.var.add").firstMatch
        var places: [String] = []
        for step in 0..<(2 * count + 4) where !(element.exists && element.isHittable) {
            places.append(add.exists ? "\(Int(add.frame.minY))" : "-")
            let down = step < count
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.975, dy: down ? 0.86 : 0.66))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.975, dy: down ? 0.66 : 0.86))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        guard !(element.exists && element.isHittable) else { return }
        // The result bundle can't be read from a phone, the log can: what the editor shows, with frames.
        let tree = app.debugDescription.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let editor = tree.drop { !$0.contains("ax.editor.") }.filter { !$0.contains("ax.library") && ($0.contains("identifier:") || $0.contains("label:") || $0.contains("Keyboard")) }
        XCTFail("\(element) not in reach; exists: \(element.exists); keyboards: \(app.keyboards.count); \"Add\" was at \(places.joined(separator: " "));\n"
            + editor.prefix(140).joined(separator: "\n"))
    }
}
