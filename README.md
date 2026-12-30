# Enforcement

An iPhone app that turns books into things you do. Upload an ebook, a scan or a picture of pages; Claude reads every
page of it. Describe a situation (optional), and you get what the book says you can do about it, and when.

- **Library.** EPUB, Kindle (MOBI, AZW, AZW3, KF8, Print Replica), PDF with text or scanned, FB2, DjVu, CHM, CBZ / CBR /
  CB7 / CBT, Word, OpenDocument, Pages, PowerPoint, RTF, HTML, Markdown, plain text, photos and scanned pages. Scans are
  read on the phone (Vision). The files and everything taken from them are stored on the phone; for an analysis the text
  goes to Anthropic. Copy-protected books can't be opened.
- **Analysis.** The main ideas with how, when and when not, a chapter map, where the book is weak. Every quote is
  compared with the text on the phone; one that is not in the book is not shown as a quote.
- **Situation.** A plan: what is going on, 4 to 8 moves with steps, words to say, the moment, its signs, what to do if it
  fails, mistakes to avoid, and a cue card. When it is the wrong book, the plan says so and names three that fit.
  The same situation can be used with another book, one from the library or a new one. Afterwards "What happened?" makes
  the next plan.
- **Enforce.** Moves become reminders; "Did you do it?" keeps the score.
- **Retention.** The crux as keywords and absurd moving pictures after Harry Lorayne and Tony Buzan: a story chain,
  number pegs, a memory walk, a mind map, first letters, and tests after 10 minutes, a day, a week, a month, six months.
- **Ask the book.** Answers with page numbers that open the page.
- **Reading.** Eight colour themes, among them true-black OLED and a Kindle mode that turns pages; six typefaces.
- Face ID lock, and one file that moves the library between phones.

It uses the Anthropic API with your own key, kept in the phone's keychain. The model is chosen before every run
(Claude Opus 5.6 is preselected) and the cost is estimated first.

## Building

No Xcode project: `build.sh` calls the Swift compiler.

- `bash build.sh`: for TrollStore, iOS 16.0 and later.
- `ENFORCEMENT_FLAVOR=stock bash build.sh`: for iOS 27 and later, to be signed with a certificate. A reading carries on
  in the background there with iOS's own progress display.

`tests/run.sh` checks the logic against a stand-in for the API, `tests/run_books.sh` and `tests/run_native.sh` the book
readers, `tools/sim_test.sh` photographs every screen in the simulator with an invented library and uploads a book the
way a finger does (`tests/ui`).

Other people's work in it: [docs/THIRD-PARTY.md](docs/THIRD-PARTY.md).
