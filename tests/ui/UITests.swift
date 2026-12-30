import XCTest

/// Upload the way a finger does it: the menu, Apple's file chooser, a file, "Open". The app and the file "Tapped Book"
/// (On My iPhone) are put there by tools/sim_test.sh; the pictures and the text of every step go to its output.
final class UITests: XCTestCase {
    @MainActor
    private func step(_ s: String) {
        print("STEP \(s)")
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = s
        a.lifetime = .keepAlways
        add(a)
    }

    @MainActor
    func testUpload() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.cobradarsh.enforcement")
        app.activate()
        let upload = app.buttons["Upload a book or pictures"]
        XCTAssert(upload.waitForExistence(timeout: 20), "no Upload button")
        upload.tap()
        let files = app.buttons["Files: ebooks, documents, pictures"]
        XCTAssert(files.waitForExistence(timeout: 10), "no Files line in the menu")
        step("1 menu")
        files.tap()
        open(app)
        // The app is itself again, and after the import it offers the analysis by itself.
        let sheet = app.staticTexts["Where will you use it?"]
        let came = sheet.waitForExistence(timeout: 40)
        step("5 after Open")
        if !came { print(app.debugDescription) }
        XCTAssert(came, "nothing happened after Open")
    }

    /// Apple's file chooser: finds "Tapped Book", taps it and "Open".
    @MainActor
    private func open(_ app: XCUIApplication) {
        // The chooser opens on Recents, on the folder of the last time, or on the list of places.
        let book = app.cells.matching(NSPredicate(format: "label BEGINSWITH[c] 'Tapped Book'")).firstMatch
        if !book.waitForExistence(timeout: 12) {
            step("2 chooser")
            for place in ["Browse", "On My iPhone"] {
                let there = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH[c] %@", place)).firstMatch
                if there.waitForExistence(timeout: 6), there.isHittable { there.tap() }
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
    }

    /// The button under the three better books. tools/sim_test.sh has opened that plan.
    @MainActor
    private func another(_ app: XCUIApplication) {
        app.activate()
        let button = app.buttons["Use this situation with another book"]
        if !button.waitForExistence(timeout: 20) { print(app.debugDescription) }
        XCTAssert(button.exists, "no button")
        for _ in 0..<5 where !button.isHittable { app.swipeUp() }
        button.tap()
    }

    /// A situation goes to a book of the library: the button, the book, "Go on", "Start". The plan comes from the stand-in.
    @MainActor
    func testAnotherBook() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.cobradarsh.enforcement")
        another(app)
        let book = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Small Hinges'")).firstMatch
        if !book.waitForExistence(timeout: 10) { print(app.debugDescription) }
        XCTAssert(book.exists, "no list of books")
        book.tap()
        step("8 which book")
        sleep(1)
        step("8b which book, a second later")
        app.buttons["Go on"].tap()
        let start = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start'")).firstMatch
        let ready = start.waitForExistence(timeout: 15)
        step("9 before the start")
        if !ready { print(app.debugDescription) }
        XCTAssert(ready, "no sheet with the models")
        start.tap()
        let made = app.staticTexts["How far this book helps"].waitForExistence(timeout: 90)
        step("10 its own plan")
        if !made { print(app.debugDescription) }
        XCTAssert(made, "no plan with the other book")
    }

    /// The same with a book that is not here yet: the button, Upload, Apple's chooser, "Open". The sheet for the plan has
    /// to come by itself, with the situation.
    @MainActor
    func testAnotherUpload() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.cobradarsh.enforcement")
        another(app)
        upload(app, "Files: ebooks, documents, pictures")
        open(app)
        carried(app, "12 the plan for the new book")
    }

    /// And with the photo of a page: Apple's photos close, then the sheet, and then the plan is offered.
    @MainActor
    func testAnotherPhoto() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.cobradarsh.enforcement")
        another(app)
        upload(app, "Photos")
        // The page is a picture of today, put there by tools/sim_test.sh; the others are Apple's samples of 2009 to 2018.
        let all = app.images.matching(NSPredicate(format: "label CONTAINS[c] 'photo' OR label CONTAINS[c] 'screenshot'"))
        _ = all.firstMatch.waitForExistence(timeout: 25)
        step("13 photos")
        let labels = all.allElementsBoundByIndex.map { $0.label }
        print("STEP photos: \(labels)")
        guard let n = labels.firstIndex(where: { l in !["2009", "2011", "2012", "2018"].contains { l.contains($0) } }) else {
            print(app.debugDescription)
            return XCTFail("no picture of today")
        }
        all.element(boundBy: n).tap()
        let add = app.buttons.matching(NSPredicate(format: "label IN {'Add', 'Done'}")).firstMatch
        if !add.waitForExistence(timeout: 10) { print(app.debugDescription) }
        XCTAssert(add.exists, "no Add")
        step("14 photo chosen")
        add.tap()
        carried(app, "15 the plan for the photo")
    }

    /// "Upload" on the sheet, and one line of its menu.
    @MainActor
    private func upload(_ app: XCUIApplication, _ line: String) {
        let upload = app.buttons["Upload a book or pictures"]
        if !upload.waitForExistence(timeout: 10) { print(app.debugDescription) }
        XCTAssert(upload.exists, "no Upload on the sheet")
        for _ in 0..<3 where !upload.isHittable { app.swipeUp() }
        step("11 upload on the sheet")
        upload.tap()
        let entry = app.buttons[line]
        XCTAssert(entry.waitForExistence(timeout: 10), "no \(line) in the menu")
        entry.tap()
    }

    /// The sheet for the plan, with the situation that was carried over.
    @MainActor
    private func carried(_ app: XCUIApplication, _ name: String) {
        let mine = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'For: Before every important day'")).firstMatch
        let came = mine.waitForExistence(timeout: 60)
        step(name)
        if !came { print(app.debugDescription) }
        XCTAssert(came, "the situation did not come along")
    }

    /// A plan whose book doesn't fit and that has no other books yet: one tap brings three. tools/sim_test.sh has opened
    /// it, with a stand-in for Claude.
    @MainActor
    func testBetterBooks() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.cobradarsh.enforcement")
        app.activate()
        let ask = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Suggest three books'")).firstMatch
        if !ask.waitForExistence(timeout: 20) { print(app.debugDescription) }
        XCTAssert(ask.exists, "no button")
        for _ in 0..<4 where !ask.isHittable { app.swipeUp() }
        step("6 before the tap")
        ask.tap()
        let came = app.staticTexts["Where to begin"].firstMatch.waitForExistence(timeout: 30)
        step("7 after the tap")
        if !came { print(app.debugDescription) }
        XCTAssert(came, "no books came")
    }
}
