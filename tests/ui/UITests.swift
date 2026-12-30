import XCTest

/// Upload the way a finger does it: the menu, Apple's file chooser, a file, "Open". The app and the file "Tapped Book"
/// (On My iPhone) are put there by tools/sim_test.sh; the pictures and the text of every step go to its output.
final class UITests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "com.cobradarsh.enforcement")

    override func setUp() { continueAfterFailure = false }

    private func step(_ s: String) {
        print("STEP \(s)")
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = s
        a.lifetime = .keepAlways
        add(a)
    }

    private func named(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH[c] %@", text)).firstMatch
    }

    func testUpload() {
        app.activate()
        let upload = app.buttons["Upload a book or pictures"]
        XCTAssert(upload.waitForExistence(timeout: 20), "no Upload button")
        upload.tap()
        let files = app.buttons["Files: ebooks, documents, pictures"]
        XCTAssert(files.waitForExistence(timeout: 10), "no Files line in the menu")
        step("1 menu")
        files.tap()

        // The chooser opens on Recents, on the folder of the last time, or on the list of places.
        let book = app.cells.matching(NSPredicate(format: "label BEGINSWITH[c] 'Tapped Book'")).firstMatch
        if !book.waitForExistence(timeout: 12) {
            step("2 chooser")
            for place in ["Browse", "On My iPhone"] {
                let b = named(place)
                if b.waitForExistence(timeout: 6), b.isHittable { b.tap() }
                if book.waitForExistence(timeout: 4) { break }
            }
        }
        if !book.exists { print(app.debugDescription) }
        XCTAssert(book.exists, "the book is not in the chooser")
        step("3 book found")
        book.tap()
        let open = app.buttons["Open"]
        if open.waitForExistence(timeout: 6) {
            step("4 chosen")
            open.tap()
        } else {
            print("there is no Open button")
        }
        // The app is itself again, and after the import it offers the analysis by itself.
        let sheet = app.staticTexts["Where will you use it?"]
        let came = sheet.waitForExistence(timeout: 40)
        step("5 after Open")
        if !came { print(app.debugDescription) }
        XCTAssert(came, "nothing happened after Open")
    }
}
