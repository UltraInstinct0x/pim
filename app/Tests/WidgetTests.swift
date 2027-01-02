import CoreGraphics
import Foundation
import ImageIO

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
            expectEqual(mapped?.mode, "snapshot", "an older payload without mode reads as snapshot")
            expectEqual(mapped?.usesSnapshot, true, "snapshot mode draws the HTML snapshot")
            let nativeJSON = #"{"id":"w2","session":"s1","sessionName":"S","name":"N","title":"T","families":["small"],"mode":"native","version":1,"revision":1,"spec":{"items":[{"type":"text","content":"Hi"}]},"updatedAt":1700000000000}"#
            let nativePayload = try? JSONDecoder().decode(WidgetSourcePayload.self, from: Data(nativeJSON.utf8))
            let native = nativePayload?.source(host: "h1")
            expectEqual(native?.mode, "native", "a payload's mode is kept")
            expectEqual(native?.usesSnapshot, false, "native mode opts out of snapshots")
            // A catalog written before mode existed still decodes, as snapshot mode.
            let legacySource = #"{"host":"h1","id":"w1","session":"s1","sessionName":"Plan the garden","name":"Budget","title":"Budget","families":["small"],"version":2,"revision":5,"spec":{"items":[{"type":"text","content":"Hi"}]},"savedAt":1700000000000}"#
            let legacy = try? JSONDecoder().decode(WidgetSource.self, from: Data(legacySource.utf8))
            expectEqual(legacy?.mode, "snapshot", "a catalog without mode decodes as snapshot")
            expectEqual(legacy?.key, "h1/w1", "the legacy catalog entry keeps its key")
            // Switching mode is a drawing change (worth a reload).
            expect(WidgetSource(host: "h1", id: "w1", session: "s1", sessionName: "Plan the garden", name: "Budget", title: "Budget", families: ["small"], version: 2, revision: 5, spec: legacy?.spec ?? .object([:]), savedAt: 1).drawsSame(as: WidgetSource(host: "h1", id: "w1", session: "s1", sessionName: "Plan the garden", name: "Budget", title: "Budget", families: ["small"], version: 2, revision: 5, spec: legacy?.spec ?? .object([:]), savedAt: 1, mode: "native")) == false, "mode is part of what draws")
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

        // MARK: HTML snapshot rules and store (WidgetSnapshotRules, WidgetSnapshotStore)

        do {
            // Family canvases and their 3x pixel sizes.
            expectEqual(WidgetSnapshotRules.size(for: "small"), CGSize(width: 170, height: 170), "small is 170×170 pt")
            expectEqual(WidgetSnapshotRules.size(for: "medium"), CGSize(width: 360, height: 170), "medium is 360×170 pt")
            expectEqual(WidgetSnapshotRules.size(for: "large"), CGSize(width: 360, height: 380), "large is 360×380 pt")
            expect(WidgetSnapshotRules.size(for: "huge") == nil, "an unknown family has no canvas")
            expectEqual(WidgetSnapshotRules.pixelSize(for: "small"), CGSize(width: 510, height: 510), "small captures at 510 px")
            expectEqual(WidgetSnapshotRules.pixelSize(for: "medium"), CGSize(width: 1080, height: 510), "medium captures at 1080×510 px")
            expectEqual(WidgetSnapshotRules.pixelSize(for: "large"), CGSize(width: 1080, height: 1140), "large captures at 1080×1140 px")
            expect(WidgetSnapshotRules.pixelSize(for: "huge") == nil, "an unknown family has no pixel size")

            // Snapshot file names: plain keys read as host-id-family.png, weird keys are hashed inside the folder.
            expectEqual(WidgetSnapshotRules.fileName(key: "h1/w1", family: "small"), "h1-w1-small.png", "a plain key names a plain file")
            expectEqual(WidgetSnapshotRules.fileName(key: "h1/w1", family: "medium"), "h1-w1-medium.png", "the family is part of the name")
            expect(WidgetSnapshotRules.fileName(key: "h1/w1", family: "huge") == nil, "an unknown family names no file")
            // The capture address carries #snapshot as a fragment only: path and query (the signed token) unchanged.
            let signed = URL(string: "https://pi.example:8443/x/khosla.ios/widget-host/s1/w1/2?pi-roam-token=t&v=2")!
            let snapAddress = WidgetSnapshotRules.snapshotAddress(signed)
            expectEqual(snapAddress.absoluteString, "https://pi.example:8443/x/khosla.ios/widget-host/s1/w1/2?pi-roam-token=t&v=2#snapshot", "snapshotAddress appends the snapshot fragment")
            expectEqual(snapAddress.fragment, "snapshot", "the fragment is snapshot")
            expectEqual(snapAddress.path, signed.path, "the signed path is unchanged")
            expectEqual(snapAddress.query, signed.query, "the signed query and token are unchanged")
            expect(WidgetCardRules.sameAddress(snapAddress, signed), "the fragment does not change which address is loaded")
            expectEqual(WidgetSnapshotRules.snapshotAddress(snapAddress).absoluteString, snapAddress.absoluteString, "snapshotAddress replaces an existing fragment without duplicating it")
            let odd = WidgetSnapshotRules.fileName(key: "h 1/../w", family: "large")
            expect(odd != nil && odd?.hasPrefix("snap-~") == true, "a key with odd characters is hashed")
            expect(odd?.contains("/") == false && odd?.contains("..") == false, "a hashed name cannot leave the folder")
            expect(WidgetSnapshotRules.fileName(key: "h1/w A", family: "small") != WidgetSnapshotRules.fileName(key: "h1/w B", family: "small"), "different keys name different files")
            expect(WidgetSnapshotRules.fileName(key: "h1/" + String(repeating: "a", count: 80), family: "small")?.hasPrefix("snap-~") == true, "an over-long key part is hashed")

            // PNG validation: the signature and the byte cap.
            let magic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
            let png = Data(magic + [0, 0, 0, 13])
            let png2 = Data(magic + [1, 2, 3])
            expect(WidgetSnapshotStore.validPNG(png), "a PNG signature is accepted")
            expect(!WidgetSnapshotStore.validPNG(Data("hello".utf8)), "a non-PNG is refused")
            expect(!WidgetSnapshotStore.validPNG(Data(magic) + Data(count: WidgetSnapshotRules.maxBytes)), "a PNG over the byte cap is refused")

            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pim.snapshot-tests." + UUID().uuidString, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let clock = Clock(Date(timeIntervalSince1970: 1_000_000))
            let reloads = Reloads()
            let store = WidgetSnapshotStore(container: directory, now: { clock.date }, reloadWidgets: { reloads.count += 1 })
            let tiny = GenuiWidgetValue.object(["items": .array([.object(["type": .string("text"), "content": .string("Hi")])])])
            func source(
                _ id: String = "w1",
                host: String = "h1",
                version: Int = 1,
                revision: Int = 1,
                families: [String] = ["small", "medium"],
                mode: String = "snapshot"
            ) -> WidgetSource {
                WidgetSource(
                    host: host, id: id, session: uuid, sessionName: "Plan the garden", name: id,
                    title: "Budget", families: families, version: version, revision: revision,
                    spec: tiny, savedAt: 1_000, mode: mode
                )
            }

            expectEqual(store.imageURL(key: "h1/w1", family: "small")?.path, directory.appendingPathComponent("widget-snapshots/h1-w1-small.png").path, "snapshots live under widget-snapshots/<host>-<id>-<family>.png")
            expect(store.imageURL(key: "h1/w1", family: "huge") == nil, "no file for an unknown family")

            // Before any render, both supported families need one; an unsupported family never does.
            let first = source()
            expectEqual(store.familiesToRender(first), ["small", "medium"], "both families need a first render")
            expectEqual(store.needsRender(first, family: "large"), false, "an unsupported family is never rendered")
            expectEqual(store.needsRender(source(mode: "native"), family: "small"), false, "a native source is never rendered")

            // Saving a PNG records version/revision and reloads; the matching source now has its image, a newer
            // revision does not (and asks for a new render).
            expectEqual(store.save(png: png, key: "h1/w1", family: "small", version: 1, revision: 1), true, "the first snapshot saves")
            expectEqual(reloads.count, 1, "one timeline reload after a save")
            expectEqual(store.needsRender(first, family: "small"), false, "the rendered family is current")
            expectEqual(store.needsRender(first, family: "medium"), true, "the other family still needs a render")
            expectEqual(store.imageData(for: first, family: "small"), png, "the widget reads the PNG for the matching revision")
            expect(store.imageData(for: first, family: "medium") == nil, "a family without a PNG has no image")
            expect(store.imageData(for: source(revision: 2), family: "small") == nil, "a stale PNG is never shown")
            expectEqual(store.needsRender(source(revision: 2), family: "small"), true, "a new revision asks for a new render")
            expect(store.imageData(for: source(version: 2, revision: 1), family: "small") == nil, "a new HTML version's PNG is stale")
            expectEqual(store.needsRender(source(version: 2, revision: 1), family: "small"), true, "a new HTML version asks for a new render")
            expect(store.imageData(for: source(mode: "native"), family: "small") == nil, "a native source never reads a snapshot")

            expectEqual(store.save(png: png, key: "h1/w1", family: "medium", version: 1, revision: 1), true, "the second family saves")
            expectEqual(store.needsRender(first, family: "medium"), false, "both families are current")
            expectEqual(store.familiesToRender(first), [], "nothing left to render")
            expectEqual(store.rendered(key: "h1/w1")?.version, 1, "the index records the version")
            expectEqual(store.rendered(key: "h1/w1")?.revision, 1, "the index records the revision")

            // A new revision's save drops the other family's PNG of the old state, so two states never mix.
            expectEqual(store.save(png: png2, key: "h1/w1", family: "small", version: 1, revision: 2), true, "a new revision saves")
            expect(store.imageData(key: "h1/w1", family: "medium") == nil, "the old revision's other family is removed")
            expectEqual(store.imageData(for: source(revision: 2), family: "small"), png2, "the new revision's PNG is shown")
            expectEqual(store.needsRender(source(revision: 2), family: "medium"), true, "the new revision needs its other family")
            expectEqual(store.rendered(key: "h1/w1")?.families.keys.sorted(), ["small"], "only the rendered family is recorded for the new revision")

            // A new version does the same.
            expectEqual(store.save(png: png, key: "h1/w1", family: "small", version: 2, revision: 2), true, "a new version saves")
            expect(store.imageData(for: source(version: 1, revision: 2), family: "small") == nil, "an older version's PNG is stale")

            // Size caps: an invalid or oversized PNG is refused and changes nothing.
            expectEqual(store.save(png: Data("nope".utf8), key: "h1/w9", family: "small", version: 1, revision: 1), false, "a non-PNG is refused")
            expectEqual(store.save(png: Data(magic) + Data(count: WidgetSnapshotRules.maxBytes), key: "h1/w9", family: "small", version: 1, revision: 1), false, "an oversized PNG is refused")
            expect(store.imageData(key: "h1/w9", family: "small") == nil, "a refused PNG leaves no file")

            // keep(host:sources:) drops keys that left the catalog, revisions that moved and families no longer supported.
            expectEqual(store.save(png: png, key: "h1/w2", family: "small", version: 1, revision: 1), true, "a second widget's snapshot saves")
            let currentW1 = source(version: 2, revision: 2, families: ["small"])
            expectEqual(store.keep(host: "h1", sources: [currentW1, source("w2")]), false, "keeping an unchanged catalog removes nothing")
            // w1 still has only small at version 2/revision 2; asking for medium-only drops its small snapshot, w2 stays.
            expectEqual(store.keep(host: "h1", sources: [source(version: 2, revision: 2, families: ["medium"]), source("w2")]), true, "keep removes stale snapshots")
            expect(store.imageData(key: "h1/w1", family: "small") == nil, "a family no longer supported drops the PNG")
            expect(store.rendered(key: "h1/w1") == nil, "the emptied record is dropped")
            expectEqual(store.imageData(for: source("w2"), family: "small"), png, "a matching widget is kept")
            // A widget that left the catalog is dropped (both its file and its index entry); w2 stays.
            expectEqual(store.save(png: png, key: "h1/w4", family: "small", version: 1, revision: 1), true, "a third widget's snapshot saves")
            expectEqual(store.keep(host: "h1", sources: [source("w2")]), true, "a removed widget is dropped")
            expect(store.imageData(key: "h1/w4", family: "small") == nil, "a removed widget's PNG is gone")
            expectEqual(store.imageData(for: source("w2"), family: "small"), png, "the kept widget stays after a removal")

            // One host's forget removes its files and index entries only.
            expectEqual(store.save(png: png, key: "h1/w3", family: "small", version: 1, revision: 1), true, "host h1 saves")
            expectEqual(store.save(png: png, key: "h2/w3", family: "small", version: 1, revision: 1), true, "host h2 saves")
            expectEqual(store.forget(host: "h1"), true, "forgetting h1 removes its snapshots")
            expect(store.imageData(key: "h1/w3", family: "small") == nil, "h1's file is gone")
            expectEqual(store.imageData(key: "h2/w3", family: "small"), png, "h2's file stays")
            expectEqual(store.forget(host: "h1"), false, "forgetting an absent host does nothing")

            // A corrupt index reads as empty (a fresh render), never crashes.
            let indexURL = directory.appendingPathComponent("widget-snapshots/index.json")
            try? Data("not json".utf8).write(to: indexURL)
            expectEqual(store.index().isEmpty, true, "a corrupt index reads empty")
            expectEqual(store.needsRender(source(), family: "small"), true, "an empty index asks for a render")

            // The file cap: the oldest renders drop once over maxFiles.
            let capStore = WidgetSnapshotStore(container: directory.appendingPathComponent("cap"), now: { clock.date }, reloadWidgets: {})
            for index in 0..<(WidgetSnapshotRules.maxFiles + 2) {
                clock.date = Date(timeIntervalSince1970: 2_000_000 + Double(index))
                expectEqual(capStore.save(png: png, key: "h1/f\(index)", family: "small", version: 1, revision: 1), true, "cap save \(index)")
            }
            expectEqual(capStore.index().count, WidgetSnapshotRules.maxFiles, "only maxFiles snapshots are kept")
            expect(capStore.imageData(key: "h1/f0", family: "small") == nil, "the oldest snapshot is dropped")
            expect(capStore.imageData(key: "h1/f\(WidgetSnapshotRules.maxFiles + 1)", family: "small") != nil, "the newest snapshot is kept")
        }

        // MARK: Widget image ids and v2 specs (GenuiWidget 0.6.0 from genui-swift)

        do {
            expectEqual(WidgetImageRules.fileName("logo.png"), "logo.png", "a plain image id names a file")
            expectEqual(WidgetImageRules.fileName("assets/hero.png"), "hero.png", "a path image id takes its base name")
            expectEqual(WidgetImageRules.fileName("../escape.png"), "escape.png", "only the base name is ever taken")
            expectEqual(WidgetImageRules.fileName(""), nil, "an empty id names nothing")
            expectEqual(WidgetImageRules.fileName("   "), nil, "a blank id names nothing")
            expectEqual(WidgetImageRules.fileName("."), nil, "a dot is not an image id")
            expectEqual(WidgetImageRules.fileName(".hidden"), nil, "a hidden file is not an image id")
            expectEqual(WidgetImageRules.fileName("a/.."), nil, "a parent step is refused")
            expectEqual(WidgetImageRules.fileName("a b.png"), nil, "spaces are refused")
            expectEqual(WidgetImageRules.fileName("logo\\evil.png"), nil, "a backslash is refused")
            expectEqual(WidgetImageRules.fileName(String(repeating: "a", count: 200)), nil, "an over-long id is refused")

            let container = URL(fileURLWithPath: "/tmp/group")
            expectEqual(
                WidgetImageRules.url(container: container, source: "assets/hero.png")?.path,
                "/tmp/group/widget-images/hero.png",
                "an image id resolves inside the App Group's widget-images folder"
            )
            expectEqual(
                WidgetImageRules.url(container: container, source: "../escape.png")?.path,
                "/tmp/group/widget-images/escape.png",
                "an escaping id cannot leave the widget-images folder"
            )
            expectEqual(WidgetImageRules.url(container: container, source: ".hidden"), nil, "an unusable id has no URL")
            expectEqual(WidgetImageRules.url(container: nil, source: "logo.png"), nil, "no App Group container, no file")

            // The package's own reader: v2 backgrounds, per-family views, figures and images.
            let spec = GenuiWidgetSpec.parse("""
            {"containerBackground":true,
             "background":{"type":"gradient","angle":90,"stops":[{"color":"#0f172a","location":0},{"color":"#1d4ed8","location":1}]},
             "views":{"small":{"items":[{"type":"ring","value":3,"total":7,"label":"Seri"}]}},
             "items":[
               {"type":"text","content":"fallback"},
               {"type":"bar","value":420,"total":600,"label":"Used"},
               {"type":"spark","values":[1,4,2,6],"label":"Week","tone":"success"},
               {"type":"image","src":"assets/hero.png","circle":true,"width":48,"height":48},
               {"type":"table","columns":["a"],"rows":[["1"]]},
               {"type":"unknown"}
             ]}
            """)
            expectEqual(spec.containerBackground, true, "v2 containerBackground is read")
            if case let .gradient(gradient)? = spec.background {
                expectEqual(gradient.stops.count, 2, "gradient stops")
                expectEqual(gradient.angle, 90, "gradient angle")
            } else { expect(false, "gradient background parses") }
            expectEqual(spec.items(for: .small).count, 1, "the small view has its own items")
            expectEqual(spec.items(for: .large).count, 4, "a family without a view falls back to the default items, unknown types dropped")
            if case let .ring(value, total, label, _, _, _, _) = spec.items(for: .small).first?.body {
                expectEqual(value, 3, "ring value")
                expectEqual(total, 7, "ring total")
                expectEqual(label, "Seri", "ring label")
            } else { expect(false, "the small view holds a ring") }
            if case let .bar(value, total, label, _, _, _) = spec.items(for: .large)[1].body {
                expectEqual(value, 420, "bar value")
                expectEqual(total, 600, "bar total")
                expectEqual(label, "Used", "bar label")
            } else { expect(false, "the second default item is a bar") }
            if case let .spark(values, label, tone, _) = spec.items(for: .large)[2].body {
                expectEqual(values, [1, 4, 2, 6], "spark values")
                expectEqual(label, "Week", "spark label")
                expectEqual(tone, .success, "spark tone")
            } else { expect(false, "the third default item is a spark") }
            if case let .image(source, _, circle, width, height, _, _) = spec.items(for: .large)[3].body {
                expectEqual(source, "assets/hero.png", "image source")
                expectEqual(circle, true, "image circle crop")
                expectEqual(width, 48, "image width")
                expectEqual(height, 48, "image height")
            } else { expect(false, "the fourth default item is an image") }

            // Limits stay the package's: 40 nodes, strings clipped to 200, list capped at 8, spark at 30.
            let manyNodes = Array(repeating: #"{"type":"text","content":"x"}"#, count: 50).joined(separator: ",")
            expectEqual(GenuiWidgetSpec.parse("{\"items\":[\(manyNodes)]}").items.count, 40, "node budget is 40")
            let long = String(repeating: "a", count: 250)
            let clipped = GenuiWidgetSpec.parse(#"{"items":[{"type":"text","content":"\#(long)"}]}"#)
            if case let .text(content, _, _, _, _) = clipped.items.first?.body {
                expectEqual(content.count, 200, "widget text is clipped to 200 characters")
            } else { expect(false, "clipped text parses") }
            let spark = Array(repeating: "1", count: 35).joined(separator: ",")
            let stats = GenuiWidgetSpec.parse("{\"items\":[{\"type\":\"spark\",\"values\":[\(spark)]}]}")
            if case let .spark(points, _, _, _) = stats.items.first?.body {
                expectEqual(points.count, 30, "spark is capped at 30 points")
            } else { expect(false, "long spark parses") }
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
        expect(WidgetCardRules.isFrameAddress(URL(string: "https://pi.example:8443/x/pi.html-widgets/frame/w/1?token=t")!, like: frameURL), "a widgets frame on the same Pi is allowed as a subframe")
        expect(!WidgetCardRules.isFrameAddress(URL(string: "https://evil.example/x/pi.html-widgets/frame/w/1")!, like: frameURL), "a frame on another host is refused")
        expect(!WidgetCardRules.isFrameAddress(URL(string: "https://pi.example:8443/x/other/w")!, like: frameURL), "another route is not a frame")
        expect(!WidgetCardRules.isFrameAddress(URL(string: "https://pi.example:8443/x/pi.html-widgets/frame/w/1")!, like: nil), "no loaded address allows no frame")

        // MARK: Timer lift rules (WidgetTimerProbeRules, WidgetTimerOverlay)

        do {
            expectEqual(WidgetTimerProbeRules.parseCountdown("05:42")?.seconds, 342, "mm:ss parses to seconds")
            expectEqual(WidgetTimerProbeRules.parseCountdown("05:42")?.showsHours, false, "mm:ss shows no hours")
            expectEqual(WidgetTimerProbeRules.parseCountdown("60:00")?.seconds, 3600, "minutes may pass 59 in mm:ss")
            expectEqual(WidgetTimerProbeRules.parseCountdown(" 1:05:00 ")?.seconds, 3900, "hh:mm:ss parses to seconds")
            expectEqual(WidgetTimerProbeRules.parseCountdown("1:05:00")?.showsHours, true, "hh:mm:ss shows hours")
            expect(WidgetTimerProbeRules.parseCountdown("12:60") == nil, "seconds 60 is no countdown")
            expect(WidgetTimerProbeRules.parseCountdown("25:00:00") == nil, "hours over 23 is no countdown")
            expect(WidgetTimerProbeRules.parseCountdown("999:00") == nil, "three-digit minutes refused")
            expect(WidgetTimerProbeRules.parseCountdown("1:2") == nil, "one-digit seconds refused")
            expect(WidgetTimerProbeRules.parseCountdown("—:—") == nil, "placeholder dashes refused")
            expect(WidgetTimerProbeRules.parseCountdown("-1:05") == nil, "negative refused")
            expect(WidgetTimerProbeRules.parseCountdown("12:34:56:78") == nil, "four parts refused")
            expect(WidgetTimerProbeRules.parseCountdown("") == nil, "empty refused")

            let canvas = CGSize(width: 170, height: 170)
            let base: Double = 1_790_000_000_000

            func probeStyle(
                fontSize: Double = 48.45,
                fontWeight: Double = 900,
                letterSpacing: Double = -3.63,
                opacity: Double = 1,
                color: [Double] = [0.239, 0.110, 0.075, 1],
                textAlign: String = "start",
                direction: String = "ltr",
                writingMode: String = "horizontal-tb",
                whiteSpace: String = "nowrap",
                tabular: Bool = true
            ) -> WidgetTimerProbe.Style {
                WidgetTimerProbe.Style(
                    fontSize: fontSize, fontWeight: fontWeight, letterSpacing: letterSpacing,
                    opacity: opacity, color: color, textAlign: textAlign, direction: direction,
                    writingMode: writingMode, whiteSpace: whiteSpace, tabular: tabular
                )
            }
            let elementRect = WidgetTimerProbe.Rect(x: 15.3, y: 44.2, w: 139.4, h: 48.45)
            let textRect = WidgetTimerProbe.Rect(x: 15.3, y: 44.2, w: 115.2, h: 48.45)
            let viewport = WidgetTimerProbe.Viewport(
                width: 170, height: 170, scale: 1, offsetLeft: 0, offsetTop: 0,
                scrollX: 0, scrollY: 0, dpr: 3
            )
            func sample(
                _ text: String,
                index: Int,
                rect explicitRect: WidgetTimerProbe.Rect? = nil,
                textRect explicitTextRect: WidgetTimerProbe.Rect? = nil,
                style explicitStyle: WidgetTimerProbe.Style? = nil,
                wallOffset: Double? = nil,
                monoOffset: Double? = nil,
                visible: Bool = true,
                leaf: Bool = true,
                singleLine: Bool = true,
                unobscured: Bool = true
            ) -> WidgetTimerProbe.Sample {
                WidgetTimerProbe.Sample(
                    text: text,
                    t: base + (wallOffset ?? Double(index) * 1050),
                    mono: monoOffset ?? Double(index) * 1050,
                    rect: explicitRect ?? elementRect,
                    textRect: explicitTextRect ?? textRect,
                    style: explicitStyle ?? probeStyle(),
                    visible: visible, leaf: leaf, singleLine: singleLine, unobscured: unobscured
                )
            }
            func probe(
                _ samples: [WidgetTimerProbe.Sample],
                status: String = "candidate",
                candidates: Int = 1,
                viewport: WidgetTimerProbe.Viewport? = viewport
            ) -> WidgetTimerProbe {
                WidgetTimerProbe(status: status, candidates: candidates, viewport: viewport, samples: samples)
            }

            // The Sayaç pilot: "05:42" → "05:41" → "05:40" over two ~1.05 s samples.
            let sayac = [
                sample("05:42", index: 0),
                sample("05:41", index: 1),
                sample("05:40", index: 2),
            ]
            let overlay = WidgetTimerProbeRules.overlay(probe: probe(sayac), canvas: canvas)
            expect(overlay != nil, "a steady mm:ss countdown becomes a timer overlay")
            if let overlay {
                expectEqual(overlay.kind, "timer", "overlay kind is timer")
                expectEqual(overlay.countdownTo, base + 341_550, "anchor is the middle of the samples' intersecting intervals")
                expectEqual(overlay.rect.x, 15.3, "rect x is kept in canvas points")
                expectEqual(overlay.rect.y, 44.2, "rect y is kept in canvas points")
                expectEqual(overlay.rect.width, 139.4, "rect width is kept in canvas points")
                expectEqual(overlay.rect.height, 48.45, "rect height is kept in canvas points")
                expectEqual(overlay.fontSize, 48.45, "font size is sampled from computed style")
                expectEqual(overlay.color.alpha, 1, "opaque colour stays opaque")
                expect(abs(overlay.color.red - 0.239) < 0.0001, "red sampled")
                expectEqual(overlay.align, .leading, "start alignment is leading")
                expectEqual(overlay.fontWeight, 900, "font weight sampled")
                expectEqual(overlay.letterSpacing, -3.63, "letter spacing sampled")
                expectEqual(overlay.showsHours, false, "mm:ss hides hours")
                expect(overlay.valid(for: canvas), "the overlay validates for its canvas")
                expectEqual(overlay.target, Date(timeIntervalSince1970: (base + 341_550) / 1000), "target date is countdownTo")
                let roundTrip = try? JSONDecoder().decode(WidgetTimerOverlay.self, from: try JSONEncoder().encode(overlay))
                expectEqual(roundTrip, overlay, "overlay round-trips through JSON")
            }

            // The real Sayaç widget's DOM, measured in a 170×170 snapshot viewport (Chromium dev probe): the fields
            // the JS probe posts decode into the probe model and the rules accept them as a timer overlay.
            let realProbeJSON = #"{"status":"candidate","candidates":1,"viewport":{"width":170,"height":170,"scale":1,"offsetLeft":0,"offsetTop":0,"scrollX":0,"scrollY":0,"dpr":3},"samples":[{"text":"12:13","t":1790000000000,"mono":21375.3,"rect":{"x":10,"y":48.578125,"w":150,"h":42.75},"textRect":{"x":10,"y":44.578125,"w":120.046875,"h":50},"style":{"fontSize":42.75,"fontWeight":900,"letterSpacing":-3.20625,"opacity":1,"color":[0.23921568627450981,0.10980392156862745,0.07450980392156863,1],"textAlign":"start","direction":"ltr","writingMode":"horizontal-tb","whiteSpace":"nowrap","tabular":true},"visible":true,"leaf":true,"singleLine":true,"unobscured":true},{"text":"12:12","t":1790000001051,"mono":22425.9,"rect":{"x":10,"y":48.578125,"w":150,"h":42.75},"textRect":{"x":10,"y":44.578125,"w":120.046875,"h":50},"style":{"fontSize":42.75,"fontWeight":900,"letterSpacing":-3.20625,"opacity":1,"color":[0.23921568627450981,0.10980392156862745,0.07450980392156863,1],"textAlign":"start","direction":"ltr","writingMode":"horizontal-tb","whiteSpace":"nowrap","tabular":true},"visible":true,"leaf":true,"singleLine":true,"unobscured":true},{"text":"12:11","t":1790000002102,"mono":23477.7,"rect":{"x":10,"y":48.578125,"w":150,"h":42.75},"textRect":{"x":10,"y":44.578125,"w":120.046875,"h":50},"style":{"fontSize":42.75,"fontWeight":900,"letterSpacing":-3.20625,"opacity":1,"color":[0.23921568627450981,0.10980392156862745,0.07450980392156863,1],"textAlign":"start","direction":"ltr","writingMode":"horizontal-tb","whiteSpace":"nowrap","tabular":true},"visible":true,"leaf":true,"singleLine":true,"unobscured":true}]}"#
            if let realProbe = try? JSONDecoder().decode(WidgetTimerProbe.self, from: Data(realProbeJSON.utf8)) {
                let real = WidgetTimerProbeRules.overlay(probe: realProbe, canvas: canvas)
                expect(real != nil, "the real Sayaç probe gets a timer overlay")
                if let real {
                    expectEqual(real.countdownTo, 1_790_000_000_000 + 732_551, "Sayaç anchor from its 12:13 → 12:12 → 12:11 samples")
                    expectEqual(real.rect.x, 10, "Sayaç slot x")
                    expectEqual(real.rect.y, 48.578125, "Sayaç slot y")
                    expectEqual(real.rect.width, 150, "Sayaç slot width")
                    expectEqual(real.rect.height, 42.75, "Sayaç slot height")
                    expectEqual(real.fontSize, 42.75, "Sayaç font size")
                    expectEqual(real.letterSpacing, -3.20625, "Sayaç letter spacing")
                    expectEqual(real.fontWeight, 900, "Sayaç weight")
                    expectEqual(real.align, .leading, "Sayaç alignment")
                    expectEqual(real.showsHours, false, "Sayaç mm:ss")
                    expect(abs(real.color.red - 0.23921568627450981) < 0.00001, "Sayaç text red")
                    expect(abs(real.color.green - 0.10980392156862745) < 0.00001, "Sayaç text green")
                    expect(abs(real.color.blue - 0.07450980392156863) < 0.00001, "Sayaç text blue")
                    expect(real.valid(for: canvas), "Sayaç overlay validates on the small canvas")
                }
            } else {
                expect(false, "the Sayaç probe JSON decodes")
            }

            // hh:mm:ss on the medium canvas, with a different box and alignment; also proves clock scaling.
            let medium = CGSize(width: 360, height: 170)
            let mediumViewport = WidgetTimerProbe.Viewport(
                width: 360, height: 170, scale: 1, offsetLeft: 0, offsetTop: 0,
                scrollX: 0, scrollY: 0, dpr: 3
            )
            let mediumElement = WidgetTimerProbe.Rect(x: 30.6, y: 22.1, w: 147.6, h: 28.9)
            let mediumText = WidgetTimerProbe.Rect(x: 30.6, y: 22.1, w: 105.4, h: 28.9)
            let mediumStyle = probeStyle(fontSize: 28.9, fontWeight: 800, letterSpacing: -2.17, textAlign: "center")
            let hours = [
                sample("1:05:00", index: 0, rect: mediumElement, textRect: mediumText, style: mediumStyle),
                sample("1:04:59", index: 1, rect: mediumElement, textRect: mediumText, style: mediumStyle),
                sample("1:04:58", index: 2, rect: mediumElement, textRect: mediumText, style: mediumStyle),
            ]
            let hoursOverlay = WidgetTimerProbeRules.overlay(probe: probe(hours, viewport: mediumViewport), canvas: medium)
            expect(hoursOverlay != nil, "a steady hh:mm:ss countdown becomes an overlay")
            if let hoursOverlay {
                expectEqual(hoursOverlay.showsHours, true, "hh:mm:ss shows hours")
                expectEqual(hoursOverlay.countdownTo, base + 3_899_550, "hh:mm:ss anchor is interpolated")
                expectEqual(hoursOverlay.align, .center, "center alignment is kept")
                expectEqual(hoursOverlay.fontWeight, 800, "weight 800 kept")
                expectEqual(hoursOverlay.rect.width, 147.6, "medium rect width kept")
            }

            // Ambiguity and instability keep the full snapshot.
            expect(WidgetTimerProbeRules.overlay(probe: probe(sayac, status: "none", candidates: 0), canvas: canvas) == nil, "no candidate: no overlay")
            expect(WidgetTimerProbeRules.overlay(probe: probe(sayac, status: "ambiguous", candidates: 2), canvas: canvas) == nil, "two candidates: no overlay")
            expect(WidgetTimerProbeRules.overlay(probe: probe(sayac, status: "unstable"), canvas: canvas) == nil, "unstable probe: no overlay")
            expect(WidgetTimerProbeRules.overlay(probe: probe(sayac, candidates: 2), canvas: canvas) == nil, "candidate count must be one")
            expect(WidgetTimerProbeRules.overlay(probe: probe(Array(sayac.prefix(2))), canvas: canvas) == nil, "fewer than three samples: no overlay")
            expect(WidgetTimerProbeRules.overlay(probe: probe(sayac, viewport: nil), canvas: canvas) == nil, "no viewport: no overlay")

            // Static text, a stopwatch and a wrong rate are rejected.
            let still = [sample("05:42", index: 0), sample("05:42", index: 1), sample("05:42", index: 2)]
            expect(WidgetTimerProbeRules.overlay(probe: probe(still), canvas: canvas) == nil, "a static time label is not a countdown")
            let countingUp = [sample("05:40", index: 0), sample("05:41", index: 1), sample("05:42", index: 2)]
            expect(WidgetTimerProbeRules.overlay(probe: probe(countingUp), canvas: canvas) == nil, "a counting-up stopwatch is not a countdown")
            let fast = [sample("05:42", index: 0), sample("05:40", index: 1), sample("05:38", index: 2)]
            expect(WidgetTimerProbeRules.overlay(probe: probe(fast), canvas: canvas) == nil, "a 2× rate is rejected by the total drop check")
            let throttled = [
                sample("05:42", index: 0, monoOffset: 0),
                sample("05:40", index: 1, monoOffset: 1050),
                sample("05:38", index: 2, monoOffset: 2100),
            ]
            expect(WidgetTimerProbeRules.overlay(probe: probe(throttled), canvas: canvas) == nil, "double drops at 1 Hz gap are rejected")
            let late = [
                sample("05:42", index: 0, wallOffset: 0, monoOffset: 0),
                sample("05:41", index: 1, wallOffset: 300, monoOffset: 300),
                sample("05:40", index: 2, wallOffset: 600, monoOffset: 600),
            ]
            expect(WidgetTimerProbeRules.overlay(probe: probe(late), canvas: canvas) == nil, "samples closer than the minimum gap are rejected")
            let clockJump = [
                sample("05:42", index: 0, wallOffset: 0, monoOffset: 0),
                sample("05:41", index: 1, wallOffset: 3100, monoOffset: 1050),
                sample("05:40", index: 2, wallOffset: 4200, monoOffset: 2100),
            ]
            expect(WidgetTimerProbeRules.overlay(probe: probe(clockJump), canvas: canvas) == nil, "a wall clock jump mid-probe is rejected")
            let short = [sample("00:03", index: 0), sample("00:02", index: 1), sample("00:01", index: 2)]
            expect(WidgetTimerProbeRules.overlay(probe: probe(short), canvas: canvas) == nil, "a timer about to expire during the probe is skipped")
            let tail = [sample("00:04", index: 0), sample("00:03", index: 1), sample("00:02", index: 2)]
            expect(WidgetTimerProbeRules.overlay(probe: probe(tail), canvas: canvas) == nil, "a target within the tail margin is skipped")
            let longMinutes = [sample("65:00", index: 0), sample("64:59", index: 1), sample("64:58", index: 2)]
            expect(WidgetTimerProbeRules.overlay(probe: probe(longMinutes), canvas: canvas) == nil, "an mm:ss countdown at 60 minutes or more keeps the full snapshot")
            let lastMinute = [sample("59:59", index: 0), sample("59:58", index: 1), sample("59:57", index: 2)]
            expect(WidgetTimerProbeRules.overlay(probe: probe(lastMinute), canvas: canvas) != nil, "59:59 mm:ss is lifted")

            // Geometry/style stability and box fit.
            let moved = [
                sample("05:42", index: 0),
                sample("05:41", index: 1, rect: WidgetTimerProbe.Rect(x: 18, y: 44.2, w: 139.4, h: 48.45)),
                sample("05:40", index: 2),
            ]
            expect(WidgetTimerProbeRules.overlay(probe: probe(moved), canvas: canvas) == nil, "moving geometry is rejected")
            let restyled = [
                sample("05:42", index: 0),
                sample("05:41", index: 1, style: probeStyle(fontSize: 40)),
                sample("05:40", index: 2),
            ]
            expect(WidgetTimerProbeRules.overlay(probe: probe(restyled), canvas: canvas) == nil, "changing font size is rejected")
            let recolored = [
                sample("05:42", index: 0),
                sample("05:41", index: 1, style: probeStyle(color: [0.9, 0.1, 0.1, 1])),
                sample("05:40", index: 2),
            ]
            expect(WidgetTimerProbeRules.overlay(probe: probe(recolored), canvas: canvas) == nil, "changing colour is rejected")
            let notTabular = probe(sayac.enumerated().map { sample($1.text, index: $0, style: probeStyle(tabular: false)) })
            expect(WidgetTimerProbeRules.overlay(probe: notTabular, canvas: canvas) == nil, "non-tabular digits are rejected")
            let rtl = probe(sayac.enumerated().map { sample($1.text, index: $0, style: probeStyle(direction: "rtl")) })
            expect(WidgetTimerProbeRules.overlay(probe: rtl, canvas: canvas) == nil, "right-to-left text is rejected")
            let wrapping = probe(sayac.enumerated().map { sample($1.text, index: $0, style: probeStyle(whiteSpace: "normal")) })
            expect(WidgetTimerProbeRules.overlay(probe: wrapping, canvas: canvas) == nil, "wrapping text is rejected")
            let narrow = WidgetTimerProbe.Rect(x: 15.3, y: 44.2, w: 60, h: 48.45)
            let clipped = probe(sayac.enumerated().map { sample($1.text, index: $0, rect: narrow, textRect: textRect) })
            expect(WidgetTimerProbeRules.overlay(probe: clipped, canvas: canvas) == nil, "text wider than its element box is rejected")
            let outside = WidgetTimerProbe.Rect(x: 120, y: 44.2, w: 139.4, h: 48.45)
            let overflow = probe(sayac.enumerated().map { sample($1.text, index: $0, rect: outside, textRect: WidgetTimerProbe.Rect(x: 120, y: 44.2, w: 115.2, h: 48.45)) })
            expect(WidgetTimerProbeRules.overlay(probe: overflow, canvas: canvas) == nil, "an element outside the viewport is rejected")
            let hidden = probe(sayac.enumerated().map { sample($1.text, index: $0, unobscured: false) })
            expect(WidgetTimerProbeRules.overlay(probe: hidden, canvas: canvas) == nil, "an obscured element is rejected")
            let scaledViewport = WidgetTimerProbe.Viewport(
                width: 170, height: 170, scale: 1.5, offsetLeft: 0, offsetTop: 0,
                scrollX: 0, scrollY: 0, dpr: 3
            )
            expect(WidgetTimerProbeRules.overlay(probe: probe(sayac, viewport: scaledViewport), canvas: canvas) == nil, "a zoomed viewport is rejected")
            let scrolled = WidgetTimerProbe.Viewport(
                width: 170, height: 170, scale: 1, offsetLeft: 0, offsetTop: 0,
                scrollX: 4, scrollY: 0, dpr: 3
            )
            expect(WidgetTimerProbeRules.overlay(probe: probe(sayac, viewport: scrolled), canvas: canvas) == nil, "a scrolled viewport is rejected")
            let wrongViewport = WidgetTimerProbe.Viewport(
                width: 980, height: 170, scale: 1, offsetLeft: 0, offsetTop: 0,
                scrollX: 0, scrollY: 0, dpr: 3
            )
            expect(WidgetTimerProbeRules.overlay(probe: probe(sayac, viewport: wrongViewport), canvas: canvas) == nil, "a viewport that is not the canvas is rejected")
            let badColor = probe(sayac.enumerated().map { sample($1.text, index: $0, style: probeStyle(color: [])) })
            expect(WidgetTimerProbeRules.overlay(probe: badColor, canvas: canvas) == nil, "an unparsed colour is rejected")
            let faint = probe(sayac.enumerated().map { sample($1.text, index: $0, style: probeStyle(opacity: 0.02)) })
            expect(WidgetTimerProbeRules.overlay(probe: faint, canvas: canvas) == nil, "invisible text is rejected")
            let badWeight = probe(sayac.enumerated().map { sample($1.text, index: $0, style: probeStyle(fontWeight: 1000)) })
            expect(WidgetTimerProbeRules.overlay(probe: badWeight, canvas: canvas) == nil, "out-of-range weight is rejected")
            let badAlign = probe(sayac.enumerated().map { sample($1.text, index: $0, style: probeStyle(textAlign: "justify")) })
            expect(WidgetTimerProbeRules.overlay(probe: badAlign, canvas: canvas) == nil, "an unsupported alignment is rejected")
            let noFlags = probe(sayac.enumerated().map { sample($1.text, index: $0, leaf: false) })
            expect(WidgetTimerProbeRules.overlay(probe: noFlags, canvas: canvas) == nil, "a non-leaf element is rejected")

            // Overlay validation, independent of the probe.
            let good = WidgetTimerOverlay(
                kind: "timer", countdownTo: base + 60_000,
                rect: .init(x: 10, y: 20, width: 120, height: 40),
                fontSize: 36, color: .init(red: 0.2, green: 0.1, blue: 0.05, alpha: 1),
                align: .leading, fontWeight: 700, letterSpacing: -2, showsHours: false
            )
            expect(good.valid(for: canvas), "a well-formed overlay validates")
            expect(!WidgetTimerOverlay(
                kind: "stopwatch", countdownTo: base, rect: good.rect, fontSize: 36, color: good.color,
                align: .leading, fontWeight: 700, letterSpacing: 0, showsHours: false
            ).valid(for: canvas), "an unknown kind is refused")
            expect(!WidgetTimerOverlay(
                kind: "timer", countdownTo: base, rect: .init(x: -20, y: 0, width: 40, height: 40),
                fontSize: 36, color: good.color, align: .leading, fontWeight: 700, letterSpacing: 0, showsHours: false
            ).valid(for: canvas), "a rect off the canvas is refused")
            expect(!WidgetTimerOverlay(
                kind: "timer", countdownTo: base, rect: .init(x: 10, y: 10, width: 20, height: 10),
                fontSize: 36, color: good.color, align: .leading, fontWeight: 700, letterSpacing: 0, showsHours: false
            ).valid(for: canvas), "a box too small for the font is refused")
            expect(!WidgetTimerOverlay(
                kind: "timer", countdownTo: base, rect: good.rect, fontSize: 36,
                color: .init(red: 1.2, green: 0, blue: 0, alpha: 1), align: .leading, fontWeight: 700, letterSpacing: 0, showsHours: false
            ).valid(for: canvas), "a colour outside 0...1 is refused")
            expect(!WidgetTimerOverlay(
                kind: "timer", countdownTo: .nan, rect: good.rect, fontSize: 36, color: good.color,
                align: .leading, fontWeight: 700, letterSpacing: 0, showsHours: false
            ).valid(for: canvas), "a non-finite target is refused")

            // Geometry check for the hide call: the element must match the probed rect and stay put.
            let hide = WidgetTimerHide(
                ok: true, before: WidgetTimerProbe.Rect(x: 15.3, y: 44.2, w: 139.4, h: 48.45),
                after: WidgetTimerProbe.Rect(x: 15.3, y: 44.2, w: 139.4, h: 48.45)
            )
            expect(WidgetTimerProbeRules.geometryUnchanged(hide, expected: elementRect.cgRect, canvas: canvas, viewport: viewport), "unchanged geometry passes")
            let shifted = WidgetTimerHide(
                ok: true, before: WidgetTimerProbe.Rect(x: 15.3, y: 44.2, w: 139.4, h: 48.45),
                after: WidgetTimerProbe.Rect(x: 15.3, y: 50.2, w: 139.4, h: 48.45)
            )
            expect(!WidgetTimerProbeRules.geometryUnchanged(shifted, expected: elementRect.cgRect, canvas: canvas, viewport: viewport), "geometry that moved after hiding is rejected")
            expect(!WidgetTimerProbeRules.geometryUnchanged(WidgetTimerHide(ok: false, before: nil, after: nil), expected: elementRect.cgRect, canvas: canvas, viewport: viewport), "a failed hide is rejected")
            let wrongExpected = CGRect(x: 30, y: 44.2, width: 139.4, height: 48.45)
            expect(!WidgetTimerProbeRules.geometryUnchanged(hide, expected: wrongExpected, canvas: canvas, viewport: viewport), "a hide that does not match the probed rect is rejected")
        }

        // MARK: Snapshot index: timer overlays and masked PNGs

        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pim.timer-tests." + UUID().uuidString, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let clock = Clock(Date(timeIntervalSince1970: 1_000_000))
            let reloads = Reloads()
            let store = WidgetSnapshotStore(container: directory, now: { clock.date }, reloadWidgets: { reloads.count += 1 })
            let tiny = GenuiWidgetValue.object(["items": .array([.object(["type": .string("text"), "content": .string("Hi")])])])
            func source(_ id: String = "w1", version: Int = 1, revision: Int = 1, families: [String] = ["small", "medium"], mode: String = "snapshot") -> WidgetSource {
                WidgetSource(
                    host: "h1", id: id, session: uuid, sessionName: "Plan the garden", name: id,
                    title: "Sayaç", families: families, version: version, revision: revision,
                    spec: tiny, savedAt: 1_000, mode: mode
                )
            }
            let magic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
            let basePNG = Data(magic + [1, 2, 3, 4])
            let maskedPNG = Data(magic + [5, 6, 7, 8])
            let base: Double = 1_790_000_000_000
            let overlay = WidgetTimerOverlay(
                kind: "timer", countdownTo: base + 60_000,
                rect: .init(x: 15.3, y: 44.2, width: 139.4, height: 48.45),
                fontSize: 48.45, color: .init(red: 0.239, green: 0.110, blue: 0.075, alpha: 1),
                align: .leading, fontWeight: 900, letterSpacing: -3.63, showsHours: false
            )
            let first = source()
            expectEqual(store.familiesToRender(first), ["small", "medium"], "a new source renders every family")

            // A save with an overlay keeps the full PNG as the main file and the masked PNG beside it.
            expectEqual(store.save(png: basePNG, key: "h1/w1", family: "small", version: 1, revision: 1, overlay: overlay, maskedPNG: maskedPNG), true, "a snapshot with a timer lifts saves")
            expectEqual(store.maskedImageURL(key: "h1/w1", family: "small")?.lastPathComponent, "h1-w1-small-mask.png", "masked PNG lives beside the snapshot with -mask")
            expectEqual(WidgetSnapshotRules.maskedFileName(key: "h1/w1", family: "small"), "h1-w1-small-mask.png", "masked file name rule")
            expectEqual(WidgetSnapshotRules.maskedFileName(key: "h1/w1", family: "huge"), nil, "an unknown family has no masked name")
            expect(WidgetSnapshotRules.maskedFileName(key: "h 1/../w", family: "small")?.hasPrefix("snap-~") == true, "an odd key's masked name is hashed too")
            expectEqual(store.imageData(key: "h1/w1", family: "small"), basePNG, "the full snapshot stays the main PNG")
            expectEqual(store.imageData(key: "h1/w1", family: "small-mask"), nil, "a masked name is not a family")
            expectEqual(store.imageData(key: "h1/w1", family: "small"), basePNG, "the main PNG is untouched")
            let content = store.content(for: first, family: "small")
            expectEqual(content?.image, basePNG, "content returns the full snapshot as fallback")
            expectEqual(content?.overlay, overlay, "content returns the timer overlay")
            expectEqual(content?.masked, maskedPNG, "content returns the masked PNG")
            expectEqual(store.overlay(for: first, family: "small"), overlay, "overlay lookup returns the timer")
            expect(store.overlay(for: first, family: "medium") == nil, "a family without an overlay has none")
            expect(store.content(for: source(revision: 2), family: "small") == nil, "a stale revision reads no content")
            expect(store.overlay(for: source(revision: 2), family: "small") == nil, "a stale revision reads no overlay")
            expect(store.content(for: source(mode: "native"), family: "small") == nil, "a native source reads no snapshot")
            expectEqual(store.rendered(key: "h1/w1")?.overlays?["small"], overlay, "the index records the overlay")
            expectEqual(store.rendered(key: "h1/w1")?.probe, WidgetSnapshotRules.probeVersion, "the index records the probe version")
            expectEqual(store.familiesToRender(first), ["medium"], "the lifted family is current; the other still needs a render")
            expectEqual(reloads.count, 1, "one reload after the lifted save")

            // A legacy index record (no probe field) asks for one more render so the DOM gets probed.
            let indexURL = directory.appendingPathComponent("widget-snapshots/index.json")
            let rawIndex = (try? Data(contentsOf: indexURL)) ?? Data()
            var object = (try? JSONSerialization.jsonObject(with: rawIndex)) as? [String: Any] ?? [:]
            var record = object["h1/w1"] as? [String: Any] ?? [:]
            record.removeValue(forKey: "probe")
            object["h1/w1"] = record
            if let legacyData = try? JSONSerialization.data(withJSONObject: object) { try? legacyData.write(to: indexURL) }
            expectEqual(store.needsRender(first, family: "small"), true, "a record without the probe version asks for a re-render")
            expectEqual(store.needsRender(first, family: "medium"), true, "the unrendered family still asks")
            expectEqual(store.content(for: first, family: "small")?.overlay, overlay, "without probe metadata the overlay still reads, but the probe re-runs on render")
            expectEqual(store.save(png: basePNG, key: "h1/w1", family: "small", version: 1, revision: 1, overlay: overlay, maskedPNG: maskedPNG), true, "a re-probe save works")
            expectEqual(store.needsRender(first, family: "small"), false, "after a probe save the family is current")

            // Saving without an overlay drops the old overlay and masked file, keeping the full snapshot.
            expectEqual(store.save(png: basePNG, key: "h1/w1", family: "small", version: 1, revision: 1), true, "a plain save clears the lift")
            expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("widget-snapshots/h1-w1-small-mask.png").path) == false, "the masked PNG is removed when no overlay is kept")
            expect(store.overlay(for: first, family: "small") == nil, "the overlay is dropped")
            expect(store.content(for: first, family: "small")?.masked == nil, "content has no masked PNG")
            expectEqual(store.imageData(for: first, family: "small"), basePNG, "the full snapshot is drawn alone")

            // An invalid overlay or masked PNG saves the full snapshot only (fallback).
            let badOverlay = WidgetTimerOverlay(
                kind: "timer", countdownTo: base, rect: .init(x: -50, y: 0, width: 10, height: 10),
                fontSize: 48, color: overlay.color, align: .leading, fontWeight: 900, letterSpacing: 0, showsHours: false
            )
            expectEqual(store.save(png: basePNG, key: "h1/w2", family: "small", version: 1, revision: 1, overlay: badOverlay, maskedPNG: maskedPNG), true, "an overlay off the canvas still saves the snapshot")
            expect(store.overlay(for: source("w2"), family: "small") == nil, "an overlay off the canvas is not recorded")
            expectEqual(store.save(png: basePNG, key: "h1/w3", family: "small", version: 1, revision: 1, overlay: overlay, maskedPNG: Data("nope".utf8)), true, "a masked non-PNG still saves the snapshot")
            expect(store.overlay(for: source("w3"), family: "small") == nil, "a masked non-PNG drops the overlay")
            expect(store.maskedImageURL(key: "h1/w3", family: "small").flatMap { FileManager.default.fileExists(atPath: $0.path) } == false, "a masked non-PNG leaves no masked file")

            // A new revision removes the old masked file and overlay of every family, so states never mix.
            expectEqual(store.save(png: basePNG, key: "h1/w4", family: "small", version: 1, revision: 1, overlay: overlay, maskedPNG: maskedPNG), true, "w4 small with overlay saves")
            expectEqual(store.save(png: basePNG, key: "h1/w4", family: "medium", version: 1, revision: 1, overlay: overlay, maskedPNG: maskedPNG), true, "w4 medium with overlay saves")
            expectEqual(store.save(png: maskedPNG, key: "h1/w4", family: "small", version: 1, revision: 2, overlay: overlay, maskedPNG: maskedPNG), true, "w4 new revision saves")
            expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("widget-snapshots/h1-w4-medium-mask.png").path) == false, "the old revision's masked file is removed")
            expect(store.overlay(for: source("w4", revision: 2), family: "medium") == nil, "the old revision's overlay is gone")
            expectEqual(store.overlay(for: source("w4", revision: 2), family: "small"), overlay, "the new revision's overlay is recorded")

            // keep() and forget() remove masked files too.
            expectEqual(store.save(png: basePNG, key: "h1/w5", family: "small", version: 1, revision: 1, overlay: overlay, maskedPNG: maskedPNG), true, "w5 saves with overlay")
            expect(store.maskedImageURL(key: "h1/w5", family: "small").map { FileManager.default.fileExists(atPath: $0.path) } == true, "w5 has a masked file")
            expectEqual(store.keep(host: "h1", sources: [source("w4", revision: 2, families: ["small"])]), true, "keep drops removed sources and families")
            expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("widget-snapshots/h1-w5-small-mask.png").path) == false, "keep removes the dropped widget's masked file")
            expectEqual(store.save(png: basePNG, key: "h1/w6", family: "small", version: 1, revision: 1, overlay: overlay, maskedPNG: maskedPNG), true, "w6 saves with overlay")
            expectEqual(store.forget(host: "h1"), true, "forget removes a host")
            expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("widget-snapshots/h1-w6-small-mask.png").path) == false, "forget removes the masked file")

            // A masked PNG write failure fails the save without recording the overlay and leaves no stale masked file
            // (the full snapshot is what the widget draws).
            let blockedMasked = directory.appendingPathComponent("widget-snapshots/h1-w7-small-mask.png")
            try? FileManager.default.createDirectory(at: blockedMasked, withIntermediateDirectories: true)
            expectEqual(store.save(png: basePNG, key: "h1/w7", family: "small", version: 1, revision: 1, overlay: overlay, maskedPNG: maskedPNG), false, "a masked PNG write failure fails the save")
            expect(store.overlay(for: source("w7"), family: "small") == nil, "a failed masked write records no overlay")
            expect(FileManager.default.fileExists(atPath: blockedMasked.path) == false, "a failed masked write leaves no masked path")

            // Old index files without overlays/probe decode as before.
            let legacyRecord = try? JSONDecoder().decode(RenderedSnapshot.self, from: Data(#"{"version":1,"revision":1,"families":{"small":1000}}"#.utf8))
            expectEqual(legacyRecord?.families["small"], 1000, "a legacy index record decodes")
            expect(legacyRecord?.overlays == nil, "a legacy index record has no overlays")
            expect(legacyRecord?.probe == nil, "a legacy index record has no probe version")
        }

        // MARK: Mask audit pixels

        do {
            let width = 20
            let height = 20
            let base = [UInt8](repeating: 10, count: width * height * 4)
            var masked = base
            // Change pixels inside the timer box (5,5)-(12,12).
            for y in 6..<12 {
                for x in 6..<12 {
                    masked[(y * width + x) * 4] = 200
                }
            }
            let rect = CGRect(x: 5, y: 5, width: 7, height: 7)
            expect(WidgetTimerMaskAudit.localized(base: base, masked: masked, width: width, height: height, rect: rect), "changes confined to the timer rect pass")
            expect(!WidgetTimerMaskAudit.localized(base: base, masked: base, width: width, height: height, rect: rect), "a masked capture identical to the base is refused")
            var outside = masked
            // A single strongly changed pixel outside the box: outside fraction 0.0005 of 351 pixels is 0 allowed.
            outside[(1 * width + 1) * 4] = 255
            expect(!WidgetTimerMaskAudit.localized(base: base, masked: outside, width: width, height: height, rect: rect), "a change outside the timer rect is refused")
            expect(!WidgetTimerMaskAudit.localized(base: base, masked: masked, width: width, height: height, rect: CGRect(x: 100, y: 100, width: 5, height: 5)), "a rect outside the image is refused")
            expect(!WidgetTimerMaskAudit.localized(base: base, masked: Array(masked.dropLast()), width: width, height: height, rect: rect), "mismatched buffers are refused")
            expect(!WidgetTimerMaskAudit.localized(base: [UInt8](repeating: 0, count: 8), masked: [UInt8](repeating: 1, count: 8), width: 2, height: 2, rect: rect), "tiny buffers with no covered pixels are refused")

            // PNG round-trip: build two small PNGs with the same rule and audit them.
            func png(width: Int, height: Int, fill: (Int, Int) -> [UInt8]) -> Data? {
                var bytes = [UInt8](repeating: 0, count: width * height * 4)
                for y in 0..<height {
                    for x in 0..<width {
                        let pixel = fill(x, y)
                        let index = (y * width + x) * 4
                        bytes[index] = pixel[0]
                        bytes[index + 1] = pixel[1]
                        bytes[index + 2] = pixel[2]
                        bytes[index + 3] = pixel[3]
                    }
                }
                let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
                guard let provider = CGDataProvider(data: Data(bytes) as CFData),
                      let image = CGImage(
                          width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                          bytesPerRow: width * 4, space: space,
                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                          provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
                      ) else { return nil }
                let data = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
                CGImageDestinationAddImage(destination, image, nil)
                guard CGImageDestinationFinalize(destination) else { return nil }
                return data as Data
            }
            // The small canvas now has an off-centre top rect whose margin cannot cover a vertical mirror, so a
            // flipped decode would be caught here too.
            let smallCanvas = CGSize(width: 12, height: 12)
            let smallRect = CGRect(x: 3, y: 1, width: 6, height: 3)
            let baseData = png(width: 12, height: 12) { _, _ in [255, 255, 255, 255] }
            let maskedData = png(width: 12, height: 12) { x, y in
                (x >= 4 && x < 8 && y >= 1 && y < 4) ? [20, 20, 20, 255] : [255, 255, 255, 255]
            }
            let mirroredSmall = png(width: 12, height: 12) { x, y in
                (x >= 4 && x < 8 && y >= 7 && y < 10) ? [20, 20, 20, 255] : [255, 255, 255, 255]
            }
            let wrongData = png(width: 12, height: 12) { x, y in
                (x == 0 && y == 0) || (x >= 4 && x < 8 && y >= 1 && y < 4) ? [20, 20, 20, 255] : [255, 255, 255, 255]
            }
            if let baseData, let maskedData, let mirroredSmall, let wrongData {
                expect(WidgetTimerMaskAudit.localized(basePNG: baseData, maskedPNG: maskedData, canvas: smallCanvas, rect: smallRect, fontSize: 4, scale: 1), "PNG audit passes when only the timer pixels changed")
                expect(!WidgetTimerMaskAudit.localized(basePNG: baseData, maskedPNG: wrongData, canvas: smallCanvas, rect: smallRect, fontSize: 4, scale: 1), "PNG audit refuses a change outside the timer rect")
                expect(!WidgetTimerMaskAudit.localized(basePNG: baseData, maskedPNG: mirroredSmall, canvas: smallCanvas, rect: smallRect, fontSize: 4, scale: 1), "PNG audit refuses a change at the vertically mirrored position")
                expect(!WidgetTimerMaskAudit.localized(basePNG: baseData, maskedPNG: maskedData, canvas: CGSize(width: 12, height: 12), rect: smallRect, fontSize: 4, scale: 3), "PNG audit refuses a pixel-size mismatch")
            } else {
                expect(false, "test PNGs could be encoded")
            }

            // decode() keeps the image's top row at buffer row 0 (top-left origin like the DOM).
            let orderData = png(width: 2, height: 2) { x, y in
                switch (x, y) {
                case (0, 0): [255, 0, 0, 255]
                case (1, 0): [0, 255, 0, 255]
                case (0, 1): [0, 0, 255, 255]
                default: [255, 255, 255, 255]
                }
            }
            if let orderData, let pixels = WidgetTimerMaskAudit.decode(orderData) {
                expectEqual(pixels.width, 2, "decode width")
                expectEqual(pixels.height, 2, "decode height")
                expectEqual(Array(pixels.bytes[0..<4]), [255, 0, 0, 255], "decode row 0 is the image's top row (top-left red)")
                expectEqual(Array(pixels.bytes[4..<8]), [0, 255, 0, 255], "decode row 0 right is green")
                expectEqual(Array(pixels.bytes[8..<12]), [0, 0, 255, 255], "decode row 1 left is blue (not flipped)")
            } else {
                expect(false, "the 2×2 PNG decodes")
            }

            // Full family canvases at 3x with the Sayaç pilot's off-centre top box: the real failure case (a
            // 510×510 capture whose hidden digits changed rows 145...274 but were read mirrored) and the large
            // 1080×1140 canvas. The mirror test puts the same box at height - maxY and must be refused.
            let white: [UInt8] = [255, 255, 255, 255]
            let ink: [UInt8] = [20, 20, 20, 255]
            func pixelBox(_ rect: CGRect, scale: CGFloat) -> (minX: Int, maxX: Int, minY: Int, maxY: Int) {
                (Int((rect.minX * scale).rounded(.down)), Int((rect.maxX * scale).rounded(.up)),
                 Int((rect.minY * scale).rounded(.down)), Int((rect.maxY * scale).rounded(.up)))
            }
            func boxedPNG(width: Int, height: Int, box: (minX: Int, maxX: Int, minY: Int, maxY: Int)?) -> Data? {
                png(width: width, height: height) { x, y in
                    if let box, x >= box.minX, x < box.maxX, y >= box.minY, y < box.maxY { return ink }
                    return white
                }
            }
            let fullCanvas = CGSize(width: 170, height: 170)
            let fullRect = CGRect(x: 10, y: 48.578125, width: 150, height: 42.75)
            let fullBox = pixelBox(fullRect, scale: 3)
            let fullMirror = (minX: fullBox.minX, maxX: fullBox.maxX, minY: 510 - fullBox.maxY, maxY: 510 - fullBox.minY)
            let base510 = boxedPNG(width: 510, height: 510, box: nil)
            let masked510 = boxedPNG(width: 510, height: 510, box: fullBox)
            let mirrored510 = boxedPNG(width: 510, height: 510, box: fullMirror)
            if let base510, let masked510, let mirrored510 {
                expect(WidgetTimerMaskAudit.localized(basePNG: base510, maskedPNG: masked510, canvas: fullCanvas, rect: fullRect, fontSize: 42.75, scale: 3), "510×510 Sayaç capture passes when only the top box changed")
                expect(!WidgetTimerMaskAudit.localized(basePNG: base510, maskedPNG: mirrored510, canvas: fullCanvas, rect: fullRect, fontSize: 42.75, scale: 3), "510×510 Sayaç capture refuses changes at the mirrored rows")
            } else {
                expect(false, "the 510×510 PNGs could be encoded")
            }
            let largeCanvas = CGSize(width: 360, height: 380)
            let largeRect = CGRect(x: 24, y: 18.5, width: 288, height: 48)
            let largeBox = pixelBox(largeRect, scale: 3)
            let largeMirror = (minX: largeBox.minX, maxX: largeBox.maxX, minY: 1140 - largeBox.maxY, maxY: 1140 - largeBox.minY)
            let baseLarge = boxedPNG(width: 1080, height: 1140, box: nil)
            let maskedLarge = boxedPNG(width: 1080, height: 1140, box: largeBox)
            if let baseLarge, let maskedLarge {
                expect(WidgetTimerMaskAudit.localized(basePNG: baseLarge, maskedPNG: maskedLarge, canvas: largeCanvas, rect: largeRect, fontSize: 42.75, scale: 3), "1080×1140 capture passes when only the top box changed")
                let mirroredLarge = boxedPNG(width: 1080, height: 1140, box: largeMirror)
                expect(!WidgetTimerMaskAudit.localized(basePNG: baseLarge, maskedPNG: mirroredLarge ?? Data(), canvas: largeCanvas, rect: largeRect, fontSize: 42.75, scale: 3), "1080×1140 capture refuses changes at the mirrored rows")
            } else {
                expect(false, "the 1080×1140 PNGs could be encoded")
            }
        }

        if failures > 0 {
            print("\(failures) test(s) failed")
            exit(1)
        }
        print("All widget tests passed.")
    }
}
