import Foundation

/// Persistent unit tests for the code the app and its widgets share, and for route building in `PiClient`.
/// Run with `./app/Tests/run.sh` (macOS, Xcode's `swiftc`). No simulator or Pi is needed.
@main
struct WidgetTests {
    @MainActor static func main() {
        var failures = 0

        func expect(_ condition: Bool, _ message: String) {
            if !condition {
                failures += 1
                print("FAIL: \(message)")
            }
        }

        func expectEqual<T: Equatable>(_ got: T, _ want: T, _ message: String) {
            if got != want {
                failures += 1
                print("FAIL: \(message): got \(got), want \(want)")
            }
        }

        // MARK: fixtures

        final class Clock: @unchecked Sendable {
            var date: Date
            init(_ date: Date) { self.date = date }
        }

        final class Reloads: @unchecked Sendable {
            var count = 0
        }

        final class Seen: @unchecked Sendable {
            var snapshots: [HostSnapshot?] = []
        }

        struct Fixture {
            let store: WidgetStore
            let directory: URL
            let clock: Clock
            let reloads: Reloads
        }

        func makeStore() -> Fixture {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pim.tests." + UUID().uuidString, isDirectory: true)
            let clock = Clock(Date(timeIntervalSince1970: 1_000_000))
            let reloads = Reloads()
            let store = WidgetStore(container: directory, now: { clock.date }, reloadWidgets: { reloads.count += 1 })
            return Fixture(store: store, directory: directory, clock: clock, reloads: reloads)
        }

        func cleanup(_ f: Fixture) {
            try? FileManager.default.removeItem(at: f.directory)
        }

        let uuid = "01a2d1d7-e313-7499-9f0a-a9fb66c772ec"
        func account(_ host: String) -> Account {
            Account(origin: URL(string: host)!, token: "token")
        }
        func session(
            _ id: String,
            name: String? = nil,
            place: Place? = nil,
            touchedAt: Double = 1_000,
            state: SessionRow.State = .idle,
            unread: Bool = false,
            work: Work? = nil
        ) -> SessionRow {
            var row = SessionRow(id: id, name: name ?? id, place: place, touchedAt: touchedAt, state: state, unread: unread)
            row.work = work
            return row
        }
        func question(_ id: String, session: String? = nil, text: String = "Which bed?", at: Double = 5) -> Question {
            Question(id: id, session: session, place: "Garden", question: text, why: "why", choices: nil, answerable: true, at: at)
        }

        // MARK: PimLink

        let roundTrip = PimLink.session(host: "legacy", id: uuid, name: "Plan & share? #2 / 東京")
        expectEqual(
            PimLink.parse(roundTrip),
            .session(host: "legacy", id: uuid, name: "Plan & share? #2 / 東京"),
            "PimLink round-trip"
        )
        expectEqual(PimLink.parse(PimLink.home), .home, "PimLink home parses")
        expectEqual(
            PimLink.parse(URL(string: "pim://session?host=legacy&id=\(uuid)")!),
            .session(host: "legacy", id: uuid, name: uuid),
            "PimLink missing name falls back to id"
        )
        expectEqual(
            PimLink.parse(PimLink.session(host: "legacy", id: uuid, name: "")),
            .session(host: "legacy", id: uuid, name: uuid),
            "PimLink empty name falls back to id"
        )
        let longName = String(repeating: "a", count: 500)
        expectEqual(
            PimLink.parse(PimLink.session(host: "legacy", id: uuid, name: longName)),
            .session(host: "legacy", id: uuid, name: String(repeating: "a", count: PimLink.maxNameLength)),
            "PimLink caps name length"
        )
        expect(PimLink.parse(URL(string: "https://session?host=legacy&id=\(uuid)")!) == nil, "PimLink rejects another scheme")
        expect(PimLink.parse(URL(string: "pim://other?host=legacy&id=\(uuid)")!) == nil, "PimLink rejects another host")
        expect(PimLink.parse(URL(string: "pim://session?host=legacy")!) == nil, "PimLink requires id")
        expect(PimLink.parse(URL(string: "pim://session?id=\(uuid)")!) == nil, "PimLink requires host")
        expect(PimLink.parse(URL(string: "pim://session?host=legacy&id=%ZZ")!) == nil, "PimLink rejects broken percent-encoding")
        expect(PimLink.parse(URL(string: "pim://session?host=legacy&id=%2e%2e%2fsecret")!) == nil, "PimLink rejects encoded traversal")
        expect(PimLink.parse(URL(string: "pim://session?host=legacy&id=%2e%2e")!) == nil, "PimLink rejects encoded dot-dot")

        for bad in ["", "..", ".", "../x", "a/b", "a\\b", "a b", "a?b", "sessions%2F", "é", String(repeating: "a", count: 129)] {
            let encoded = bad.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? bad
            let url = URL(string: "pim://session?host=legacy&id=\(encoded)")
            expect(url.flatMap(PimLink.parse) == nil, "PimLink rejects id \(bad.debugDescription)")
            expect(PimLink.session(host: "legacy", id: bad, name: "x") == PimLink.home, "PimLink builder refuses id \(bad.debugDescription)")
        }
        for badHost in ["", "..", "a/b", "a b", String(repeating: "h", count: 129)] {
            let encoded = badHost.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? badHost
            expect(
                URL(string: "pim://session?host=\(encoded)&id=\(uuid)").flatMap(PimLink.parse) == nil,
                "PimLink rejects host \(badHost.debugDescription)"
            )
        }

        let sessionLink = PimLink.session(host: "h1", id: uuid, name: "One")
        expectEqual(
            PimLink.destination(for: sessionLink, hosts: ["h1", "h2"]),
            .session(host: "h1", id: uuid, name: "One"),
            "destination opens a session on a known host"
        )
        expect(PimLink.destination(for: sessionLink, hosts: ["h2"]) == nil, "destination rejects an unknown host")
        expect(PimLink.destination(for: sessionLink, hosts: []) == nil, "destination rejects when no host is signed in")
        expectEqual(PimLink.destination(for: PimLink.home, hosts: ["h1", "h2"]), .home(host: "h1"), "home opens the first host")
        expect(PimLink.destination(for: PimLink.home, hosts: []) == nil, "home needs a first host")
        expect(PimLink.destination(for: URL(string: "https://example.com")!, hosts: ["h1"]) == nil, "destination rejects other schemes")

        // A widget link opens the session widget's sheet on its host.
        let widgetLink = PimLink.widget(host: "h1", session: uuid, id: "w-1", name: "Budget")
        expectEqual(
            PimLink.parse(widgetLink),
            .widget(host: "h1", session: uuid, id: "w-1", name: "Budget"),
            "PimLink widget round-trip"
        )
        expectEqual(
            PimLink.destination(for: widgetLink, hosts: ["h1", "h2"]),
            .widget(host: "h1", session: uuid, id: "w-1", name: "Budget"),
            "widget destination opens on a known host"
        )
        expect(PimLink.destination(for: widgetLink, hosts: ["h2"]) == nil, "widget destination rejects an unknown host")
        expectEqual(
            PimLink.parse(URL(string: "pim://widget?host=h1&session=\(uuid)&id=w-1")!),
            .widget(host: "h1", session: uuid, id: "w-1", name: "w-1"),
            "widget link without a name falls back to the widget id"
        )
        expect(PimLink.parse(URL(string: "pim://widget?host=h1&session=\(uuid)")!) == nil, "widget link needs an id")
        expect(PimLink.parse(URL(string: "pim://widget?host=h1&session=../x&id=w-1")!) == nil, "widget link rejects a bad session")
        expect(PimLink.widget(host: "h1", session: "../x", id: "w-1", name: "x") == PimLink.home, "widget builder refuses a bad session")

        // MARK: PiClient route URLs

        let origin = URL(string: "https://pi.example:8443")!
        expectEqual(
            PiClient.route(origin: origin, path: "sessions/\(uuid)")?.absoluteString,
            "https://pi.example:8443/x/khosla.ios/sessions/\(uuid)",
            "route builds the plugin prefix and path"
        )
        expectEqual(
            PiClient.route(origin: origin, path: "sessions/\(uuid)/steps/2")?.absoluteString,
            "https://pi.example:8443/x/khosla.ios/sessions/\(uuid)/steps/2",
            "route keeps subpaths"
        )
        for bad in ["", "sessions/../admin", "sessions/../../admin", "sessions/./x", "sessions//x", "sessions/a\\b", "/home"] {
            expect(PiClient.route(origin: origin, path: bad) == nil, "route refuses \(bad.debugDescription)")
        }
        let encodedDotDot = PiClient.route(origin: origin, path: "sessions/%2e%2e")
        expectEqual(
            encodedDotDot?.absoluteString,
            "https://pi.example:8443/x/khosla.ios/sessions/%252e%252e",
            "route percent-encodes a percent sign instead of decoding it"
        )
        expectEqual(
            PiClient.fileURL(origin: origin, id: uuid, machine: "mac", path: "a/b.txt")?.absoluteString,
            "https://pi.example:8443/x/pi.files/download/\(uuid)/mac/a/b.txt",
            "fileURL builds a download URL"
        )
        expect(PiClient.fileURL(origin: origin, id: uuid, machine: "mac", path: "../../etc/passwd") == nil, "fileURL refuses dot-dot")
        expect(PiClient.fileURL(origin: origin, id: "../x", machine: "mac", path: "a") == nil, "fileURL refuses dot-dot id")
        expect(PiClient.fileURL(origin: origin, id: uuid, machine: "mac", path: "./a") == nil, "fileURL refuses dot")

        // MARK: Transcript pictures: DTO decoding, URL building and raster rules

        do {
            let json = """
            {
              "id": "s1", "name": "Plan", "versions": {"items": "v2-1-5-5", "live": "x"}, "more": false,
              "working": false, "writing": "", "failure": "",
              "items": [
                {"kind": "input", "id": "1", "mine": true, "text": "", "files": [],
                 "images": [
                   {"id": "e-10-0-2", "mime": "image/jpeg", "width": 1200, "height": 800, "name": "a.jpg",
                    "source": {"kind": "entry", "entry": 10, "message": 0, "part": 2}},
                   {"id": "bad-source", "mime": "image/png", "source": {"kind": "webdav", "path": "/x"}},
                   {"id": "bad-job", "mime": "image/png", "source": {"kind": "entry", "entry": 0, "message": 0, "part": 2}},
                   {"id": "f-abcdefghijklmnopqrstuv", "mime": "image/png",
                    "source": {"kind": "file", "machine": "m1", "path": "/tmp/uploads/s1/x.png"}}
                 ]},
                {"kind": "steps", "id": "11-steps", "steps": [
                  {"id": "call_1", "entry": 11, "tool": "codemode", "detail": "a script", "kind": "script",
                   "verb": "Ran a script", "object": "a script", "state": "done", "imageCount": 2}
                 ],
                 "featuredImages": [
                  {"id": "f-xxxxxxxxxxxxxxxxxxxxxx", "mime": "image/jpeg", "name": "grok.jpg",
                   "source": {"kind": "file", "machine": "m1", "path": "/home/u/.local/share/pi/uploads/s1/grok.jpg"}}
                 ]},
                {"kind": "answer", "id": "12", "text": "Here", "at": 5,
                 "images": [
                   {"id": "e-12-0-1", "mime": "image/webp", "width": 3, "height": 4,
                    "source": {"kind": "entry", "entry": 12, "message": 0, "part": 1}}
                 ]},
                {"kind": "answer", "id": "13", "text": "No picture", "at": 6,
                 "images": [{"id": "gone", "source": {"kind": "entry", "entry": 1}}]}
              ]
            }
            """
            let transcript = try JSONDecoder().decode(Transcript.self, from: Data(json.utf8))
            let items = transcript.items ?? []
            expectEqual(items.count, 4, "items with pictures all decode")
            expectEqual(items[0].images?.map(\.id), ["e-10-0-2", "f-abcdefghijklmnopqrstuv"], "malformed pictures are dropped one by one")
            expectEqual(items[0].images?[0].width, 1200, "picture width decodes")
            expectEqual(items[0].images?[0].source, .entry(entry: 10, message: 0, part: 2), "entry picture source")
            expectEqual(items[1].steps?[0].imageCount, 2, "step image count decodes")
            expectEqual(items[1].featuredImages?.first?.name, "grok.jpg", "featured images decode")
            expectEqual(items[1].featuredImages?.first?.source, .file(machine: "m1", path: "/home/u/.local/share/pi/uploads/s1/grok.jpg"), "file picture source")
            expectEqual(items[2].images?.first?.mime, "image/webp", "answer picture decodes")
            expectEqual(items[3].images, nil, "an item whose only picture is malformed keeps its words")
            let roundTrip = try JSONDecoder().decode(TranscriptImage.self, from: try JSONEncoder().encode(items[0].images![0]))
            expectEqual(roundTrip, items[0].images![0], "picture DTO round-trips")

            let detail = try JSONDecoder().decode(StepDetail.self, from: Data("""
            {"input": "code", "output": "[picture]", "diff": "", "failed": false, "cut": false,
             "images": [
               {"id": "e-51-0-1", "mime": "image/png", "width": 120, "height": 80,
                "source": {"kind": "entry", "entry": 51, "message": 0, "part": 1}},
               {"id": "broken", "mime": "image/png", "source": {"kind": "entry", "entry": -1, "message": 0, "part": 1}}
             ]}
            """.utf8))
            expectEqual(detail.images?.map(\.id), ["e-51-0-1"], "step detail pictures decode, broken ones dropped")
            let oldDetail = try JSONDecoder().decode(StepDetail.self, from: Data("{\"input\":\"x\",\"output\":\"y\",\"diff\":\"\",\"failed\":false,\"cut\":false}".utf8))
            expectEqual(oldDetail.images, nil, "an older plugin's step detail still decodes")
        } catch {
            failures += 1
            print("FAIL: transcript picture decode threw: \(error)")
        }

        let entryPicture = TranscriptImage(
            id: "e-51-0-1", mime: "image/png", width: 120, height: 80,
            source: .entry(entry: 51, message: 0, part: 1)
        )
        let filePicture = TranscriptImage(
            id: "f-abc", mime: "image/jpeg", name: "made.jpg",
            source: .file(machine: "m1", path: "/home/u/.local/share/pi/uploads/s1/made.jpg")
        )
        expectEqual(
            PiClient.imageURL(origin: origin, session: uuid, agent: nil, image: entryPicture)?.absoluteString,
            "https://pi.example:8443/x/khosla.ios/sessions/\(uuid)/images/51/e-51-0-1",
            "entry picture URL uses the checked image route"
        )
        expectEqual(
            PiClient.imageURL(origin: origin, session: uuid, agent: "42", image: entryPicture)?.absoluteString,
            "https://pi.example:8443/x/khosla.ios/sessions/\(uuid)/images/51/e-51-0-1?agent=42",
            "a subagent picture URL carries the conversation"
        )
        expectEqual(
            PiClient.imageURL(origin: origin, session: uuid, agent: nil, image: filePicture)?.absoluteString,
            "https://pi.example:8443/x/pi.files/download/\(uuid)/m1/home/u/.local/share/pi/uploads/s1/made.jpg",
            "a generated picture URL uses Pi's files download route"
        )
        let traversalPicture = TranscriptImage(
            id: "f-bad", mime: "image/jpeg",
            source: .file(machine: "m1", path: "/uploads/s1/../../etc/passwd")
        )
        expect(PiClient.imageURL(origin: origin, session: uuid, agent: nil, image: traversalPicture) == nil, "dot-dot file picture URL is refused")
        let badIdPicture = TranscriptImage(
            id: "x/y", mime: "image/png",
            source: .entry(entry: 1, message: 0, part: 0)
        )
        expect(PiClient.imageURL(origin: origin, session: uuid, agent: nil, image: badIdPicture) == nil, "a slash in a picture id is refused")

        expectEqual(ImageRules.contentType("Image/JPEG; charset=binary"), "image/jpeg", "content type is lower-cased without parameters")
        expect(ImageRules.allowedMime("image/png"), "png is allowed")
        expect(!ImageRules.allowedMime("image/svg+xml"), "svg is not allowed")
        expect(ImageRules.matchesSignature(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00]), mime: "image/png"), "png signature matches")
        expect(!ImageRules.matchesSignature(Data("<svg>".utf8), mime: "image/png"), "markup is no png")
        expect(ImageRules.matchesSignature(Data([0xFF, 0xD8, 0xFF, 0x00]), mime: "image/jpeg"), "jpeg signature matches")
        expect(ImageRules.matchesSignature(Data("GIF89a".utf8), mime: "image/gif"), "gif signature matches")
        expect(ImageRules.matchesSignature(Data("RIFFxxxxWEBP".utf8), mime: "image/webp"), "webp signature matches")
        expect(ImageRules.dimensionsAllowed(width: 4000, height: 3000), "normal dimensions allowed")
        expect(!ImageRules.dimensionsAllowed(width: 12_001, height: 10), "too wide refused")
        expect(!ImageRules.dimensionsAllowed(width: 10_000, height: 10_000), "too many pixels refused")
        expect(!ImageRules.dimensionsAllowed(width: 0, height: 10), "zero dimension refused")
        let keyA = ImageRules.cacheKey(account: "a", session: "s1", agent: nil, image: entryPicture)
        let keyB = ImageRules.cacheKey(account: "b", session: "s1", agent: nil, image: entryPicture)
        let keyC = ImageRules.cacheKey(account: "a", session: "s2", agent: nil, image: entryPicture)
        expect(keyA != keyB && keyA != keyC, "picture cache keys are scoped to sign-in and session")

        // MARK: Transcript items: sender kinds, conversations and outcomes decode, unknown ones are left out

        do {
            let json = """
            {
              "id": "s1", "name": "Plan", "versions": {"items": "1-5-5", "live": "x"}, "more": false,
              "working": false, "writing": "", "failure": "",
              "items": [
                {"kind": "input", "id": "1", "author": "Goku", "mine": true, "authorKind": "person", "text": "Plan the garden", "files": []},
                {"kind": "input", "id": "2", "author": "scout", "mine": false, "authorKind": "subagent", "conversation": "42", "outcome": "failed", "text": "Lost the trail", "files": []},
                {"kind": "input", "id": "3", "author": "Chief", "mine": false, "authorKind": "agent", "session": "menu", "text": "From another session", "files": []},
                {"kind": "input", "id": "4", "author": "Robo", "mine": false, "authorKind": "robot", "outcome": "exploded", "text": "What?", "files": []},
                {"kind": "input", "id": "5", "author": "scout", "mine": false, "authorKind": "subagent", "conversation": "43", "outcome": "stopped", "text": "Stopped", "files": []}
              ]
            }
            """
            let transcript = try JSONDecoder().decode(Transcript.self, from: Data(json.utf8))
            let items = transcript.items ?? []
            expectEqual(items.map(\.id), ["1", "2", "3", "4", "5"], "sender items all decode")
            expectEqual(items[0].authorKind, .person, "person kind")
            expectEqual(items[0].senderIcon == nil, true, "a person has no sender icon")
            expectEqual(items[1].authorKind, .subagent, "subagent kind")
            expectEqual(items[1].conversation, "42", "subagent conversation")
            expectEqual(items[1].outcome, .failed, "subagent outcome")
            expectEqual(items[1].senderIcon, "cpu", "subagent icon")
            expectEqual(items[1].senderName, "scout", "subagent name")
            expectEqual(items[1].outcome?.word, "failed", "failed outcome word")
            expectEqual(items[2].authorKind, .agent, "agent kind")
            expectEqual(items[2].session, "menu", "agent session")
            expect(items[3].authorKind == nil, "an unknown author kind is left out, not fatal")
            expect(items[3].outcome == nil, "an unknown outcome is left out, not fatal")
            expectEqual(items[3].text, "What?", "an item with unknown sender fields keeps its words")
            expectEqual(items[3].senderName, "Robo", "and its sender")
            expectEqual(items[4].outcome, .stopped, "stopped outcome")
            expectEqual(items[4].outcome?.word, "stopped", "stopped outcome word")
            let unnamed = try JSONDecoder().decode([Item].self, from: Data("""
            [
              {"kind": "input", "id": "u1", "mine": false, "authorKind": "plugin", "text": "x"},
              {"kind": "input", "id": "u2", "mine": false, "authorKind": "agent", "text": "x"},
              {"kind": "input", "id": "u3", "mine": false, "authorKind": "subagent", "text": "x"}
            ]
            """.utf8))
            expectEqual(unnamed[0].senderName, "Plugin", "an unnamed plugin sender is named Plugin")
            expectEqual(unnamed[1].senderName, "Agent", "an unnamed agent sender is named Agent")
            expectEqual(unnamed[2].senderName, "Agent", "an unnamed subagent sender is named Agent")
            expectEqual(PiClient.threadFailure(PiError.noPlugin), "This thread couldn’t be read. It may no longer be in Pi.", "a thread 404 does not claim the plugin is missing")
            expectEqual(PiClient.threadFailure(PiError.refused("No such agent.")), "No such agent.", "another failure keeps its words")
            expectEqual(Item(kind: .input, id: "pending", mine: true, text: "Sent").authorKind == nil, true, "memberwise init still builds an input")
            let widget = try JSONDecoder().decode(Item.self, from: Data("{\"kind\":\"widget\",\"id\":\"6\",\"widget\":\"w\",\"name\":\"Counter\",\"version\":2,\"json\":\"{}\"}".utf8))
            expectEqual(widget.version, 2, "widget items still decode")
            let roundTrip = try JSONDecoder().decode(Item.self, from: try JSONEncoder().encode(items[1]))
            expectEqual(roundTrip, items[1], "sender fields round-trip")
        } catch {
            failures += 1
            print("FAIL: transcript sender fields decode threw: \(error)")
        }

        // MARK: WidgetStore: App Group name and no-App-Group store

        expectEqual(WidgetStore.groupName("group.dev.pim"), "group.dev.pim", "group name accepted")
        expect(WidgetStore.groupName("group.") == nil, "empty group suffix refused")
        expect(WidgetStore.groupName("dev.pim") == nil, "prefixless group refused")
        expect(WidgetStore.groupName("") == nil, "empty group refused")
        expect(WidgetStore.groupName(nil) == nil, "absent group refused")

        do {
            let clock = Clock(Date(timeIntervalSince1970: 1_000_000))
            let reloads = Reloads()
            let store = WidgetStore(container: nil, now: { clock.date }, reloadWidgets: { reloads.count += 1 })
            let a = account("https://a.example")
            let home = Home(sessions: [session("s1", state: .working)], questions: [question("q1")])
            expectEqual(store.save([a]), false, "no App Group: save hosts is a no-op")
            expectEqual(store.save(home, account: a), false, "no App Group: save home is a no-op")
            expectEqual(store.seed(home, account: a), false, "no App Group: seed is a no-op")
            store.forget(a)
            expect(store.snapshots().isEmpty, "no App Group: snapshots empty")
            expect(store.primary == nil, "no App Group: primary nil")
            expectEqual(reloads.count, 0, "no App Group: no reload")
        }

        // MARK: HostSnapshot: label and reduction

        expectEqual(HostSnapshot.shortLabel("https://pi.example:8443"), "pi.example:8443", "short label keeps the port")
        expectEqual(HostSnapshot.shortLabel("https://a.example/"), "a.example", "short label drops the path")
        expectEqual(HostSnapshot.shortLabel("pim.local"), "pim.local", "short label passes a bare name through")
        expectEqual(HostSnapshot.shortLabel(""), "", "short label passes empty through")

        // MARK: WidgetStore: hosts list dedupe and order

        do {
            let f = makeStore()
            defer { cleanup(f) }
            let a = account("https://a.example")
            let b = account("https://b.example")
            expectEqual(f.store.save([a, b]), true, "hosts: first save writes")
            expectEqual(f.reloads.count, 1, "hosts: first save reloads once")
            let hostsRaw = (try? String(contentsOf: f.directory.appendingPathComponent("hosts.json"), encoding: .utf8)) ?? ""
            expect(hostsRaw.contains("a.example") && hostsRaw.contains("b.example"), "hosts: short host names stored")
            expect(!hostsRaw.contains("https://"), "hosts: full origin URL is not shared")
            expectEqual(f.store.save([a, b]), false, "hosts: same list does not write")
            expectEqual(f.reloads.count, 1, "hosts: same list does not reload")
            expectEqual(f.store.save([b, a]), true, "hosts: order change writes")
            expectEqual(f.reloads.count, 2, "hosts: order change reloads")
            expectEqual(f.store.save([b, a]), false, "hosts: repeated order does not write")
            expectEqual(f.reloads.count, 2, "hosts: repeated order does not reload")

            // MARK: WidgetStore: projection dedupe and reload throttle

            let place = Place(id: "garden", name: "Garden")
            let h1 = Home(
                places: [place],
                sessions: [session("s1", name: "Plan", place: place, touchedAt: 900, state: .working)],
                questions: [question("q1", session: "s1", text: "Which bed?")]
            )
            expectEqual(f.store.save(h1, account: a), true, "home: first save writes")
            expectEqual(f.reloads.count, 3, "home: first save reloads")
            let savedFirst = f.store.snapshot(for: a.id)
            expectEqual(savedFirst?.id, a.id, "home: stored under the account id")
            expectEqual(savedFirst?.label, "a.example", "home: stored label is the short host")
            expectEqual(savedFirst?.savedAt, 1_000_000_000, "home: savedAt is the read time")
            expectEqual(savedFirst?.needed, 1, "home: needed stored")
            expectEqual(savedFirst?.working, 1, "home: working stored")
            expectEqual(savedFirst?.summary, "1 needs you, 1 working", "home: summary from the stored counts")
            expectEqual(savedFirst?.rows.map(\.id), ["s1"], "home: rows stored")
            expectEqual(savedFirst?.rows.first?.name, "Plan", "home: row name stored")
            expectEqual(savedFirst?.rows.first?.place, "Garden", "home: row place name stored")
            expectEqual(savedFirst?.rows.first?.state, .working, "home: row state stored")
            expectEqual(savedFirst?.rows.first?.unread, false, "home: row unread stored")
            expectEqual(savedFirst?.rows.first?.touchedAt, 900, "home: row touchedAt stored")

            // The file itself holds only the card: no question words, why, choices, tools, chief, places, pins.
            let cardURL = f.directory.appendingPathComponent("home-\(a.id).json")
            let raw = (try? String(contentsOf: cardURL, encoding: .utf8)) ?? ""
            expect(!raw.isEmpty, "home: card file written at the host's path")
            for hidden in ["Which bed", "why", "question", "choices", "sessions", "chief", "places", "pinned", "agents", "bash"] {
                expect(!raw.contains(hidden), "home: card file does not hold \(hidden.debugDescription)")
            }
            for shown in ["savedAt", "needed", "working", "rows", "s1", "Garden"] {
                expect(raw.contains(shown), "home: card file holds \(shown.debugDescription)")
            }

            // 3 seconds later: only fields the widget does not draw change (tool in use, question's words, chief).
            f.clock.date = f.clock.date.addingTimeInterval(3)
            var h2 = h1
            h2.sessions[0].work = Work(tools: ["bash", "read"], since: 1_234, agents: 2)
            h2.questions = [question("q1", session: "s1", text: "A different question entirely")]
            h2.chief = "s1"
            expectEqual(f.store.save(h2, account: a), false, "hidden change: no write")
            expectEqual(f.reloads.count, 3, "hidden change: no reload")
            expectEqual(f.store.snapshot(for: a.id)?.savedAt, savedFirst?.savedAt, "hidden change: savedAt waits for throttled reload")

            // Same 3-second poll, but what the widget draws changes: needed goes up.
            var h3 = h2
            h3.sessions = [session("s1", name: "Plan", place: place, touchedAt: 900, state: .failed, work: Work(tools: ["bash", "read"], since: 1_234, agents: 2))]
            expectEqual(f.store.save(h3, account: a), true, "drawn change: writes")
            expectEqual(f.reloads.count, 4, "drawn change: reloads at once")
            expectEqual(f.store.snapshot(for: a.id)?.savedAt, 1_000_003_000, "drawn change: savedAt is now")
            expectEqual(f.store.snapshot(for: a.id)?.needed, 2, "drawn change: failed run and open question both stored as needed")
            expectEqual(f.store.snapshot(for: a.id)?.working, 0, "drawn change: working count stored")
            expectEqual(f.store.snapshot(for: a.id)?.rows.map(\.state), [.failed], "drawn change: row state stored")
            let rawAfter = (try? String(contentsOf: f.directory.appendingPathComponent("home-\(a.id).json"), encoding: .utf8)) ?? ""
            expect(!rawAfter.contains("bash") && !rawAfter.contains("A different question"), "drawn change: no hidden field leaked into the card")

            // Unchanged read inside the interval: still nothing.
            f.clock.date = f.clock.date.addingTimeInterval(3)
            expectEqual(f.store.save(h3, account: a), false, "unchanged inside interval: no reload")
            expectEqual(f.reloads.count, 4, "unchanged inside interval: reload count")

            // Unchanged read after the interval: one reload refreshes the "last read" time.
            f.clock.date = f.clock.date.addingTimeInterval(WidgetStore.reloadInterval)
            expectEqual(f.store.save(h3, account: a), true, "unchanged after interval: refreshes")
            expectEqual(f.reloads.count, 5, "unchanged after interval: reloads once")
            let expectedMs = f.clock.date.timeIntervalSince1970 * 1000
            expectEqual(f.store.snapshot(for: a.id)?.savedAt, expectedMs, "unchanged after interval: savedAt refreshed")
            f.clock.date = f.clock.date.addingTimeInterval(3)
            expectEqual(f.store.save(h3, account: a), false, "after refresh: no reload again")
            expectEqual(f.reloads.count, 5, "after refresh: reload count")

            // A visible change right before the interval still reloads at once.
            var h4 = h3
            h4.sessions = [session("s1", name: "Plan", place: place, touchedAt: 900, state: .needsYou, work: Work(tools: ["bash", "read"], since: 1_234, agents: 2))]
            expectEqual(f.store.save(h4, account: a), true, "visible change inside interval: reloads")
            expectEqual(f.reloads.count, 6, "visible change inside interval: reload count")

            // Throttle is per store/app, not per host: a hidden change on b inside the interval does not reload.
            let hb = Home(sessions: [session("b1", state: .working)])
            expectEqual(f.store.save(hb, account: b), true, "second host first save writes")
            expectEqual(f.reloads.count, 7, "second host first save reloads")
            var hb2 = hb
            hb2.sessions[0].work = Work(tools: ["edit"], since: 5, agents: nil)
            expectEqual(f.store.save(hb2, account: b), false, "second host hidden change: no reload")
            expectEqual(f.reloads.count, 7, "second host hidden change: reload count")
        }

        // MARK: WidgetStore: snapshots order, strict primary, seed, forget

        do {
            let f = makeStore()
            defer { cleanup(f) }
            let a = account("https://a.example")
            let b = account("https://b.example")
            let homeA = Home(sessions: [session("a1", state: .working)])
            let homeB = Home(sessions: [session("b1", state: .failed)])
            f.store.save([a, b])
            f.store.save(homeB, account: b)
            expectEqual(f.store.snapshots().map(\.id), [b.id], "snapshots: skips hosts without a Home, keeps host order")
            expect(f.store.primary == nil, "primary: nil when the first host has no Home, though the second has one")
            f.store.save(homeA, account: a)
            expectEqual(f.store.snapshots().map(\.id), [a.id, b.id], "snapshots: app host order")
            expectEqual(f.store.primary?.id, a.id, "primary: first host's Home")
            expectEqual(f.store.primary?.rows.map(\.id), ["a1"], "primary: first host's content")
            expectEqual(f.store.primary?.working, 1, "primary: first host's counts")

            // F1: a cold start's cache seed must not overwrite a newer background snapshot.
            let reloadsBeforeSeed = f.reloads.count
            f.clock.date = f.clock.date.addingTimeInterval(10)
            expectEqual(f.store.seed(Home(sessions: [session("stale")]), account: a), false, "seed: does not overwrite existing snapshot")
            expectEqual(f.reloads.count, reloadsBeforeSeed, "seed: no reload when snapshot exists")
            expectEqual(f.store.snapshot(for: a.id)?.rows.map(\.id), ["a1"], "seed: existing snapshot stays")

            // Seed on an empty host writes once.
            let c = account("https://c.example")
            f.store.save([a, b, c])
            expectEqual(f.store.seed(homeA, account: c), true, "seed: writes when no snapshot")
            expectEqual(f.store.snapshot(for: c.id)?.rows.map(\.id), ["a1"], "seed: snapshot stored")

            // Forget removes one host's Home and reloads once.
            let reloadsBeforeForget = f.reloads.count
            f.store.forget(a)
            expect(f.store.snapshot(for: a.id) == nil, "forget: removes snapshot")
            expectEqual(f.reloads.count, reloadsBeforeForget + 1, "forget: reloads once")
            f.store.forget(a)
            expectEqual(f.reloads.count, reloadsBeforeForget + 1, "forget: absent host does not reload")
            expectEqual(f.store.snapshots().map(\.id), [b.id, c.id], "forget: remaining hosts stay in order")
            expect(f.store.primary == nil, "forget: primary nil when first host is forgotten")
        }

        // MARK: WidgetStore: write lands before the reload wakes a reader

        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pim.tests." + UUID().uuidString, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let clock = Clock(Date(timeIntervalSince1970: 1_000_000))
            let seen = Seen()
            let store = WidgetStore(container: directory, now: { clock.date }, reloadWidgets: {
                // A fresh store stands for the widget process reading the container the moment the reload fires.
                let reader = WidgetStore(container: directory, now: { Date() }, reloadWidgets: {})
                seen.snapshots.append(reader.primary)
            })
            let a = account("https://a.example")
            expectEqual(store.save([a]), true, "ordered: hosts written")
            expectEqual(store.save(Home(sessions: [session("s1", name: "Plan", state: .working)]), account: a), true, "ordered: home written")
            expectEqual(seen.snapshots.count, 2, "ordered: one reload per write")
            expect(seen.snapshots.first.flatMap { $0 } == nil, "ordered: no card before the first home write")
            let atReload = seen.snapshots.last ?? nil
            expectEqual(atReload?.id, a.id, "ordered: card of the host is there at reload")
            expectEqual(atReload?.label, "a.example", "ordered: label is there at reload")
            expectEqual(atReload?.rows.map(\.id), ["s1"], "ordered: rows are there at reload")
            expectEqual(atReload?.savedAt, 1_000_000_000, "ordered: savedAt is there at reload")
        }

        // MARK: WidgetStore: first build's defaults purged

        do {
            let suite = "pim.tests." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(Data("{}".utf8), forKey: "pim.hosts")
            defaults.set(Data("{}".utf8), forKey: "pim.home.legacy")
            defaults.set(1.0, forKey: "pim.reloaded")
            defaults.set("keep", forKey: "other")
            WidgetStore.purgeLegacyDefaults(defaults)
            expect(defaults.object(forKey: "pim.hosts") == nil, "purge: hosts removed")
            expect(defaults.object(forKey: "pim.home.legacy") == nil, "purge: home card removed")
            expect(defaults.object(forKey: "pim.reloaded") == nil, "purge: reloaded time removed")
            expectEqual(defaults.string(forKey: "other"), "keep", "purge: other keys kept")
            WidgetStore.purgeLegacyDefaults(nil)
        }

        // MARK: WidgetStore: hostile ids, stale card shapes, missing files

        do {
            let f = makeStore()
            defer { cleanup(f) }
            let a = account("https://a.example")
            expectEqual(WidgetStore.hostFile("legacy"), "home-legacy.json", "file name: plain id kept")
            expectEqual(WidgetStore.hostFile(uuid), "home-\(uuid).json", "file name: UUID kept")
            let plainIds = ["x", "x2e2e2f78", "legacy", uuid, "e-abc"]
            for bad in ["", "..", "../x", "a/b", "a\\b", "a.json", String(repeating: "a", count: 65), "é", "home-~00"] {
                let name = WidgetStore.hostFile(bad)
                expect(name.hasPrefix("home-~") && name.hasSuffix(".json"), "file name: \(bad.debugDescription) is encoded with the reserved prefix")
                expect(!name.contains("..") && !name.contains("/") && !name.contains("\\"), "file name: \(bad.debugDescription) stays inside the container")
                expect(name.count <= 255, "file name: \(bad.debugDescription) fits a file name")
                expectEqual(WidgetStore.hostFile(bad), name, "file name: \(bad.debugDescription) is deterministic")
                for plain in plainIds {
                    expect(name != WidgetStore.hostFile(plain), "file name: \(bad.debugDescription) does not collide with plain id \(plain.debugDescription)")
                }
            }
            for plain in plainIds {
                let name = WidgetStore.hostFile(plain)
                expect(name.hasPrefix("home-") && !name.hasPrefix("home-~"), "file name: reserved prefix only for encoded ids, \(plain.debugDescription)")
            }
            expect(WidgetStore.hostFile("../x") != WidgetStore.hostFile("x2e2e2f78"), "file name: ../x does not collide with plain x2e2e2f78")
            expect(WidgetStore.hostFile("") != WidgetStore.hostFile("x"), "file name: empty id does not collide with plain x")

            // Very long ids are named by a digest: bounded length, still apart from each other.
            let longA = String(repeating: "a", count: 500)
            let longB = String(repeating: "a", count: 499) + "b"
            let longName = WidgetStore.hostFile(longA)
            expect(longName.hasPrefix("home-~h") && longName.count <= 76, "file name: long id is hashed to a bounded name")
            expect(longName != WidgetStore.hostFile(longB), "file name: different long ids get different files")
            expectEqual(WidgetStore.hostFile(longA), longName, "file name: long id name is deterministic")
            let maxHex = String(repeating: "a", count: 116) // 116 bytes -> 232 hex characters, still encoded in full.
            expect(WidgetStore.hostFile(maxHex).count <= 255, "file name: longest hex-encoded id fits")

            // A card in the first build's shape (the whole Home under `home`) is not read as a card.
            let legacy = "{\"id\":\"\(a.id)\",\"label\":\"https://a.example\",\"savedAt\":1,\"home\":{\"sessions\":[]}}"
            try? Data(legacy.utf8).write(to: f.directory.appendingPathComponent(WidgetStore.hostFile(a.id)))
            expect(f.store.snapshot(for: a.id) == nil, "legacy full-Home file is not read as a card")

            // A truncated or garbage card is not read either, and does not stop a fresh save.
            try? Data("not json".utf8).write(to: f.directory.appendingPathComponent("hosts.json"))
            expect(f.store.snapshots().isEmpty, "corrupt hosts file reads as no hosts")
            expect(f.store.primary == nil, "corrupt hosts file reads as no primary")
            expectEqual(f.store.save([a]), true, "corrupt hosts file is replaced by a save")
            expectEqual(f.store.save(Home(sessions: [session("s1", state: .working)]), account: a), true, "corrupt card is replaced by a save")
            expectEqual(f.store.primary?.rows.map(\.id), ["s1"], "primary reads the fresh card")
        }

        // MARK: Home rules (needed, working, summary, active, widgetRows)

        do {
            let place = Place(id: "p", name: "Garden")
            let empty = Home()
            expectEqual(empty.needed, 0, "empty needed")
            expectEqual(empty.working, 0, "empty working")
            expectEqual(empty.summary, "Nothing needs you", "empty summary")
            expect(empty.active.isEmpty, "empty active")
            expect(empty.widgetRows.isEmpty, "empty widgetRows")

            let failed = session("f1", name: "Failed", touchedAt: 200, state: .failed)
            let one = Home(sessions: [failed], questions: [])
            expectEqual(one.needed, 1, "failed counts as needed")
            expectEqual(one.summary, "1 needs you", "singular needed summary")
            expectEqual(one.active.map(\.id), ["f1"], "active holds failed first")

            let idle = session("i1", name: "Idle", touchedAt: 900, state: .idle, unread: true)
            let needs = session("n1", name: "Needs", touchedAt: 100, state: .needsYou)
            let working1 = session("w1", name: "Work 1", touchedAt: 300, state: .working)
            let working2 = session("w2", name: "Work 2", touchedAt: 400, state: .working)
            let full = Home(
                places: [place],
                sessions: [idle, working1, failed, working2, needs],
                questions: [question("q1"), question("q2")]
            )
            expectEqual(full.needed, 3, "needed counts questions + failed")
            expectEqual(full.working, 2, "working counts working sessions")
            expectEqual(full.summary, "3 need you, 2 working", "full summary")
            expectEqual(full.active.map(\.id), ["f1", "n1", "w1", "w2"], "active: needs-you first then working, Pi order")
            expectEqual(full.widgetRows.map(\.id), ["f1", "n1", "w1"], "widgetRows: active prefix 3")

            let quiet = Home(sessions: [
                session("old", touchedAt: 100), session("new", touchedAt: 500),
                session("mid", touchedAt: 300), session("low", touchedAt: 200),
            ])
            expectEqual(quiet.widgetRows.map(\.id), ["new", "mid", "low"], "widgetRows: newest three when nothing active")
        }

        // MARK: Transcript items (a notice, and a kind this app doesn't know)

        do {
            let json = #"{"id":"s1","name":"Chat","versions":{"items":"1","live":"1"},"more":false,"working":false,"writing":"","failure":"","items":[{"kind":"notice","id":"9","icon":"report","title":"Fix login","text":"Fixed login","detail":"Details","tone":"warning"},{"kind":"future","id":"10"}]}"#
            let decoded = try? JSONDecoder().decode(Transcript.self, from: Data(json.utf8))
            expectEqual(decoded?.items?.count, 1, "transcript: the notice decodes, an unknown kind is skipped")
            expectEqual(decoded?.items?.first?.kind, .notice, "notice kind")
            expectEqual(decoded?.items?.first?.icon, "report", "notice icon")
            expectEqual(decoded?.items?.first?.title, "Fix login", "notice title")
            expectEqual(decoded?.items?.first?.text, "Fixed login", "notice text")
            expectEqual(decoded?.items?.first?.detail, "Details", "notice detail")
            expectEqual(decoded?.items?.first?.tone, "warning", "notice tone")
            expectEqual(decoded?.items?.first?.isPluginThing, false, "a notice is never a plugin's hidden input")
        }

        // MARK: Widget source snapshot (SessionWidgetStore, WidgetSourcePayload, WidgetRow eligibility)

        do {
            let payloadJSON = #"{"id":"w1","session":"s1","sessionName":"Plan the garden","name":"Budget","title":"Budget","families":["small","medium"],"version":2,"revision":5,"spec":{"items":[{"type":"text","content":"Hi"}]},"updatedAt":1700000000000}"#
            let payload = try? JSONDecoder().decode(WidgetSourcePayload.self, from: Data(payloadJSON.utf8))
            let mapped = payload?.source(host: "h1")
            expectEqual(mapped?.host, "h1", "payload maps the app's host")
            expectEqual(mapped?.key, "h1/w1", "source key is host/id")
            expectEqual(mapped?.savedAt, 1_700_000_000_000, "updatedAt becomes savedAt")
            expectEqual(mapped?.title, "Budget", "source title")
            expectEqual(mapped?.families, ["small", "medium"], "source families")
            expectEqual(mapped?.spec, .object(["items": .array([.object(["type": .string("text"), "content": .string("Hi")])])]), "source spec")

            let oldRow = try? JSONDecoder().decode(WidgetRow.self, from: Data(#"{"id":"w","name":"N","version":1,"errors":0}"#.utf8))
            expectEqual(oldRow?.isEligible, false, "an old widget row decodes ineligible")
            let newRow = try? JSONDecoder().decode(
                WidgetRow.self,
                from: Data(#"{"id":"w","name":"N","version":1,"errors":0,"eligible":true,"title":"Budget","families":["small"]}"#.utf8)
            )
            expectEqual(newRow?.isEligible, true, "a source widget row decodes eligible")
            expectEqual(newRow?.title, "Budget", "a source widget row carries its title")

            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pim.session-tests." + UUID().uuidString, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let reloads = Reloads()
            let store = SessionWidgetStore(
                container: directory,
                now: { Date(timeIntervalSince1970: 1_000_000) },
                reloadWidgets: { reloads.count += 1 }
            )
            let tiny = GenuiWidgetValue.object(["items": .array([.object(["type": .string("text"), "content": .string("Hi")])])])
            func source(
                _ id: String = "w1",
                host: String = "h1",
                revision: Int = 1,
                savedAt: Double = 1_000,
                spec: GenuiWidgetValue? = nil
            ) -> WidgetSource {
                WidgetSource(
                    host: host, id: id, session: uuid, sessionName: "Plan the garden", name: id,
                    title: "Budget", families: ["small", "medium"], version: 1, revision: revision,
                    spec: spec ?? tiny, savedAt: savedAt
                )
            }

            expectEqual(store.replaceSources(host: "h1", with: [source()]), true, "first catalog write reloads")
            expectEqual(reloads.count, 1, "one reload after the first write")
            expectEqual(store.sources(), [source()], "catalog round-trips through the file")
            expectEqual(store.source(key: "h1/w1"), source(), "source by key")
            expectEqual(store.sources(host: "h1"), [source()], "sources for one host")

            // Same drawn fields (only savedAt moved) neither rewrites nor reloads.
            expectEqual(store.replaceSources(host: "h1", with: [source(savedAt: 2_000)]), false, "same drawing does not reload")
            expectEqual(reloads.count, 1, "no reload for unchanged drawing")
            // A changed revision or spec does.
            expectEqual(store.replaceSources(host: "h1", with: [source(revision: 2, savedAt: 2_000)]), true, "changed revision reloads")
            expectEqual(reloads.count, 2, "reload after the change")
            expectEqual(store.source(key: "h1/w1")?.revision, 2, "changed source is stored")

            expectEqual(store.replaceSources(host: "h2", with: [source("w2", host: "h2")]), true, "second host writes")
            expectEqual(store.sources().map(\.key), ["h1/w1", "h2/w2"], "hosts keep the app's order")
            expectEqual(store.forget(host: "h1"), true, "forget a host")
            expectEqual(store.forget(host: "h1"), false, "forgetting an absent host does nothing")
            expectEqual(store.sources().map(\.key), ["h2/w2"], "forgotten host leaves the catalog")

            // Over 128 KiB, the oldest sources drop until it fits.
            let big = String(repeating: "x", count: 60_000)
            let largeSpec = GenuiWidgetValue.object(["items": .array([.object(["type": .string("text"), "content": .string(big)])])])
            let large = [
                source("old", host: "big", savedAt: 1, spec: largeSpec),
                source("middle", host: "big", savedAt: 2, spec: largeSpec),
                source("new", host: "big", savedAt: 3, spec: largeSpec),
            ]
            expectEqual(store.replaceSources(host: "big", with: large), true, "the large catalog is accepted")
            expectEqual(store.sources(host: "big").map(\.id), ["middle", "new"], "oldest source is dropped to fit the cap")
            let catalogBytes = try? Data(contentsOf: directory.appendingPathComponent(SessionWidgetStore.fileName)).count
            expect((catalogBytes ?? Int.max) <= SessionWidgetStore.maxBytes, "catalog file stays within its cap")

            // The entity the Source picker lists.
            let entity = WidgetSourceEntity(source("w9", host: "h9"))
            expectEqual(entity.id, "h9/w9", "source entity id is the source key")
            expectEqual(entity.title, "Budget", "source entity title")
            expectEqual(entity.session, "Plan the garden", "source entity subtitle uses the session name")
        }

        // MARK: Widget-safe Genui model (supported subset, limits, dropped unsupported types)

        do {
            func parse(_ json: String) -> GenuiWidgetSpec {
                var reader = GenuiWidgetReader()
                guard let value = try? JSONDecoder().decode(GenuiWidgetValue.self, from: Data(json.utf8)) else {
                    return GenuiWidgetSpec()
                }
                return reader.spec(value)
            }
            let spec = parse("""
            {"title":"Budget","gap":4,"items":[
              {"type":"stat","label":"Spent","value":"$420","delta":"-8%","spark":[1,2,3]},
              {"type":"badge","label":"On track","tone":"success"},
              {"type":"callout","title":"Note","content":"Hi","tone":"warning"},
              {"type":"keyvalue","pairs":[["A","1"],["B","2"]]},
              {"type":"list","items":["one",{"title":"Two","desc":"Desc"}]},
              {"type":"card","title":"C","items":[{"type":"text","content":"Body","size":"caption","mono":true}]},
              {"type":"grid","cols":2,"items":[{"type":"text","content":"a"},{"type":"text","content":"b"}]},
              {"type":"table","columns":["a"],"rows":[["1"]]},
              {"type":"unknown"},
              {"type":"text","content":"after"}
            ]}
            """)
            expectEqual(spec.title, "Budget", "widget spec title")
            expectEqual(spec.gap, 4, "widget spec gap")
            expectEqual(spec.items.count, 8, "widget model keeps supported types and drops table/unknown")
            if case let .stat(label, value, delta, spark, _) = spec.items.first?.body {
                expectEqual(label, "Spent", "stat label")
                expectEqual(value, "$420", "stat value")
                expectEqual(delta, "-8%", "stat delta")
                expectEqual(spark, [1, 2, 3], "stat spark")
            } else { expect(false, "first node is a stat") }
            if case let .badge(label, tone, _) = spec.items[1].body {
                expectEqual(label, "On track", "badge label")
                expectEqual(tone, .success, "badge tone")
            } else { expect(false, "second node is a badge") }
            if case let .callout(title, content, tone) = spec.items[2].body {
                expectEqual(title, "Note", "callout title")
                expectEqual(content, "Hi", "callout content")
                expectEqual(tone, .warning, "callout tone")
            } else { expect(false, "third node is a callout") }
            if case let .keyValue(pairs) = spec.items[3].body {
                expectEqual(pairs.map(\.key), ["A", "B"], "keyvalue keys from cell arrays")
                expectEqual(pairs.map(\.value), ["1", "2"], "keyvalue values")
            } else { expect(false, "fourth node is keyvalue") }
            if case let .list(items) = spec.items[4].body {
                expectEqual(items.count, 2, "list items")
                expectEqual(items.first, .text("one"), "list text item")
                expectEqual(items.last, .entry(title: "Two", desc: "Desc"), "list entry item")
            } else { expect(false, "fifth node is a list") }
            if case let .card(title, _, _, items) = spec.items[5].body {
                expectEqual(title, "C", "card title")
                if case let .text(content, size, _, _, mono) = items.first?.body {
                    expectEqual(content, "Body", "card text content")
                    expectEqual(size, .caption, "card text size")
                    expectEqual(mono, true, "card text mono")
                } else { expect(false, "card child is text") }
            } else { expect(false, "sixth node is a card") }
            if case let .grid(cols, items) = spec.items[6].body {
                expectEqual(cols, 2, "grid cols")
                expectEqual(items.count, 2, "grid items")
            } else { expect(false, "seventh node is a grid") }
            if case let .text(content, _, _, _, _) = spec.items[7].body {
                expectEqual(content, "after", "text after dropped nodes is kept")
            } else { expect(false, "eighth node is text") }

            // Limits: strings are clipped, list/keyvalue/spark entries capped, node budget 40, depth 4.
            let long = String(repeating: "a", count: 250)
            let clipped = parse(#"{"items":[{"type":"text","content":"\#(long)"}]}"#)
            if case let .text(content, _, _, _, _) = clipped.items.first?.body {
                expectEqual(content.count, 200, "widget text is clipped to 200 characters")
            } else { expect(false, "clipped text parses") }

            let many = (1...10).map { "\"item\($0)\"" }.joined(separator: ",")
            let listed = parse("{\"items\":[{\"type\":\"list\",\"items\":[\(many)]}]}")
            if case let .list(items) = listed.items.first?.body {
                expectEqual(items.count, 8, "list is capped at 8 items")
            } else { expect(false, "long list parses") }

            let pairs = (1...10).map { "{\"key\":\"k\($0)\",\"value\":\"v\($0)\"}" }.joined(separator: ",")
            let keyValues = parse("{\"items\":[{\"type\":\"keyvalue\",\"pairs\":[\(pairs)]}]}")
            if case let .keyValue(found) = keyValues.items.first?.body {
                expectEqual(found.count, 8, "keyvalue is capped at 8 pairs")
            } else { expect(false, "long keyvalue parses") }

            let spark = Array(repeating: "1", count: 35).joined(separator: ",")
            let stats = parse("{\"items\":[{\"type\":\"stat\",\"label\":\"S\",\"value\":\"1\",\"spark\":[\(spark)]}]}")
            if case let .stat(_, _, _, points, _) = stats.items.first?.body {
                expectEqual(points?.count, 30, "spark is capped at 30 points")
            } else { expect(false, "long spark parses") }

            let manyNodes = Array(repeating: #"{"type":"text","content":"x"}"#, count: 50).joined(separator: ",")
            let capped = parse("{\"items\":[\(manyNodes)]}")
            expectEqual(capped.items.count, 40, "node budget is 40")

            func hasText(_ nodes: [GenuiWidgetNode]) -> Bool {
                for node in nodes {
                    switch node.body {
                    case .text: return true
                    case let .row(items, _), let .col(items, _), let .card(_, _, _, items), let .grid(_, items):
                        if hasText(items) { return true }
                    default: break
                    }
                }
                return false
            }
            let deep = parse(#"{"items":[{"type":"col","items":[{"type":"col","items":[{"type":"col","items":[{"type":"col","items":[{"type":"col","items":[{"type":"col","items":[{"type":"text","content":"deep"}]}]}]}]}]}]}]}"#)
            expectEqual(hasText(deep.items), false, "a node past depth 4 drops at parse time")
        }

        // MARK: Waiting forms: decode a plugin request's typed form and encode the app's answer

        do {
            let askJSON = #"{"id":"q1","session":"s1","place":"Garden","question":"Which wood? (+1)","why":"For the beds","choices":null,"answerable":false,"at":5,"form":{"kind":"ask","canAnswer":true,"handoff":false,"allowOther":true,"prompts":[{"title":"Which wood?","body":"For the beds","multiple":false,"choices":[{"label":"Larch","description":"Durable"},{"label":"Oak"}]},{"title":"Notes?","multiple":true,"choices":[]}],"submit":"Submit","decline":"Decline"}}"#
            let ask = try? JSONDecoder().decode(Question.self, from: Data(askJSON.utf8))
            expectEqual(ask?.form?.kind, .ask, "ask form kind")
            expectEqual(ask?.form?.canAnswer, true, "ask form can answer")
            expectEqual(ask?.form?.prompts?.count, 2, "ask prompts")
            expectEqual(ask?.form?.prompts?.first?.body, "For the beds", "ask prompt body")
            expectEqual(ask?.form?.prompts?.first?.choices.last?.label, "Oak", "ask prompt choice")
            expectEqual(ask?.form?.prompts?.first?.choices.first?.description, "Durable", "choice description")
            expectEqual(ask?.form?.prompts?.last?.multiple, true, "multi prompt")
            expectEqual(ask?.answerable, false, "a form request leaves the legacy answerable flag false")

            let editJSON = #"{"id":"q2","session":"s1","place":"Garden","question":"Post to #general (Garden)","why":"","choices":null,"answerable":false,"at":6,"form":{"kind":"edit","canAnswer":true,"details":[{"text":"It appears as the bot Pim, not as you."}],"text":"Hello","submit":"Post","decline":"Decline"}}"#
            let edit = try? JSONDecoder().decode(Question.self, from: Data(editJSON.utf8))
            expectEqual(edit?.form?.kind, .edit, "edit form kind")
            expectEqual(edit?.form?.text, "Hello", "edit initial text")
            expectEqual(edit?.form?.details?.first?.text, "It appears as the bot Pim, not as you.", "edit detail")

            // An older plugin's question (no form) still decodes, with no form.
            let plainJSON = #"{"id":"q3","session":"s1","place":"Garden","question":"Which bed?","why":"why","choices":["A","B"],"answerable":true,"at":7}"#
            let plain = try? JSONDecoder().decode(Question.self, from: Data(plainJSON.utf8))
            expectEqual(plain?.form, nil, "legacy question has no form")
            expectEqual(plain?.choices, ["A", "B"], "legacy choices still decode")

            func encoded(_ answer: FormAnswer) -> [String: Any] {
                guard let data = try? JSONEncoder().encode(answer),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
                return object
            }
            let askAnswer = encoded(.ask([.init(selections: ["Larch"], comment: "Good"), .init(selections: [], other: "")]))
            expectEqual(askAnswer["kind"] as? String, "ask", "ask answer kind")
            let responses = askAnswer["responses"] as? [[String: Any]]
            expectEqual(responses?.count, 2, "ask answer responses")
            expectEqual(responses?.first?["selections"] as? [String], ["Larch"], "ask answer selections")
            expectEqual(responses?.first?["comment"] as? String, "Good", "ask answer comment")
            expectEqual(responses?.last?["other"] as? String, "", "blank other survives encoding (requests a rephrase)")
            expect(responses?.last?["comment"] == nil, "absent comment is omitted")
            expectEqual(encoded(.text("The Grand"))["kind"] as? String, "text", "text answer kind")
            expectEqual(encoded(.text("The Grand"))["text"] as? String, "The Grand", "text answer text")
            expectEqual(encoded(.confirm)["kind"] as? String, "confirm", "confirm answer kind")
            let edited = encoded(.edit("Thanks"))
            expectEqual(edited["kind"] as? String, "edit", "edit answer kind")
            expectEqual(edited["text"] as? String, "Thanks", "edit answer text")
        }

        // MARK: Widget card rules: height clamp and cap, sheet version, same-Pi and same-address checks

        expectEqual(WidgetCardRules.cardCap, 2400, "card cap is back to a modest 2400 pt")
        expectEqual(WidgetCardRules.cardHeight(forContent: 10), 80, "a tiny widget keeps the 80 pt floor")
        expectEqual(WidgetCardRules.cardHeight(forContent: 80), 80, "the floor itself is kept")
        expectEqual(WidgetCardRules.cardHeight(forContent: 640), 640, "normal content is its own height")
        expectEqual(WidgetCardRules.cardHeight(forContent: 2400), 2400, "the cap itself is kept")
        expectEqual(WidgetCardRules.cardHeight(forContent: 5000), 2400, "taller content is clamped to the cap")
        expect(!WidgetCardRules.cardScrolls(content: 2400), "content at the cap does not scroll inside the card")
        expect(WidgetCardRules.cardScrolls(content: 2401), "content past the cap scrolls inside the card")

        expectEqual(WidgetCardRules.openingVersion(card: 3, item: 4), 3, "the sheet opens the version the card resolved, not the send's")
        expectEqual(WidgetCardRules.openingVersion(card: 3, item: nil), 3, "a card's resolved version opens when the send names none")
        expectEqual(WidgetCardRules.openingVersion(card: nil, item: 2), 2, "before the card loads, the send's version opens")
        expect(WidgetCardRules.openingVersion(card: nil, item: nil) == nil, "with neither, the sheet asks for the newest")

        let pi = URL(string: "https://pi.example:8443")!
        expect(WidgetCardRules.onSamePi(URL(string: "https://pi.example:8443/x/pi.html-widgets/frame/w?token=t")!, pi), "a frame on the Pi's origin is accepted")
        expect(WidgetCardRules.onSamePi(URL(string: "https://pi.example:443/x")!, URL(string: "https://pi.example:443")!), "the same host and explicit port is the same Pi")
        expect(!WidgetCardRules.onSamePi(URL(string: "http://pi.example:8443/x")!, pi), "another scheme is refused")
        expect(!WidgetCardRules.onSamePi(URL(string: "https://evil.example:8443/x")!, pi), "another host is refused")
        expect(!WidgetCardRules.onSamePi(URL(string: "https://pi.example:9443/x")!, pi), "another port is refused")

        let frameURL = URL(string: "https://pi.example:8443/x/pi.html-widgets/frame/w?token=t", relativeTo: pi)!
        expect(WidgetCardRules.sameAddress(frameURL, URL(string: "https://pi.example:8443/x/pi.html-widgets/frame/w?token=t")), "relative and absolute addresses naming the same resource match")
        expect(WidgetCardRules.sameAddress(URL(string: "https://pi.example/X?token=t")!, URL(string: "https://pi.example/X?token=t")!), "identical addresses match")
        expect(!WidgetCardRules.sameAddress(frameURL, nil), "no loaded address matches nothing")
        expect(!WidgetCardRules.sameAddress(frameURL, URL(string: "https://pi.example:8443/x/pi.html-widgets/frame/w?token=u")), "another token does not match")
        expect(!WidgetCardRules.sameAddress(frameURL, URL(string: "https://pi.example:8443/x/pi.html-widgets/frame/other?token=t")), "another path does not match")

        if failures > 0 {
            print("\(failures) test(s) failed")
            exit(1)
        }
        print("All widget tests passed.")
    }
}
