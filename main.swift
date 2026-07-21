import AppKit
import Foundation

struct ScheduleResponse: Codable {
    let data: ScheduleData
}

struct ScheduleData: Codable {
    let trains: [Train]
}

struct Train: Codable {
    let number: Int
    let type: String
    let stops: [Stop]
}

struct Stop: Codable {
    let station: String
    let scheduledDepartureTime: String
    let minutesLate: Int?
    // Present only on the live "active trains" endpoint; absent on the schedule.
    let estimatedDepartureDate: String?
}

struct ActiveTrainsResponse: Codable {
    let data: [Train]
}

class CaltrainMenuBar: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var stationItem: NSStatusItem!
    private var isNorthbound = true
    private var cachedTrains: [Train] = []
    private var activeTrains: [Int: Train] = [:]
    private var timer: Timer?
    private var selectedStation: String {
        get { UserDefaults.standard.string(forKey: "selectedStation") ?? "Hillsdale" }
        set { UserDefaults.standard.set(newValue, forKey: "selectedStation") }
    }

    private let northernTerminals = ["San Francisco", "4th & King"]
    private let southernTerminals = ["San Jose Diridon", "Tamien", "Gilroy", "San Martin", "Morgan Hill", "Capitol"]

    private let stations = [
        "San Francisco", "22nd Street", "Bayshore", "South San Francisco",
        "San Bruno", "Millbrae", "Broadway", "Burlingame", "San Mateo",
        "Hayward Park", "Hillsdale", "Belmont", "San Carlos", "Redwood City",
        "Menlo Park", "Palo Alto", "California Ave", "San Antonio",
        "Mountain View", "Sunnyvale", "Lawrence", "Santa Clara",
        "College Park", "San Jose Diridon", "Tamien",
        "Capitol", "Blossom Hill", "Morgan Hill", "San Martin", "Gilroy"
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.isVisible = true
        if let button = statusItem.button {
            button.title = "↑ ..."
            button.action = #selector(toggleDirection)
            button.target = self
        }

        stationItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        stationItem.isVisible = true
        stationItem.button?.title = selectedStation
        buildStationMenu()

        // Render immediately so the items show even before any network response.
        updateDisplay()

        fetchSchedule()
        fetchActiveTrains()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.fetchSchedule()
            self?.fetchActiveTrains()
        }
    }

    @objc private func toggleDirection() {
        isNorthbound.toggle()
        updateDisplay()
    }

    private func buildStationMenu() {
        let menu = NSMenu()
        for station in stations {
            let item = NSMenuItem(title: station, action: #selector(selectStation(_:)), keyEquivalent: "")
            item.target = self
            if station == selectedStation {
                item.state = .on
            }
            menu.addItem(item)
        }
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        stationItem.menu = menu
    }

    @objc private func selectStation(_ sender: NSMenuItem) {
        selectedStation = sender.title
        stationItem.button?.title = selectedStation
        buildStationMenu()
        fetchSchedule()
        fetchActiveTrains()
    }

    private func fetchSchedule() {
        let cal = Calendar.current
        let now = Date()
        let year = cal.component(.year, from: now)
        let month = cal.component(.month, from: now)
        let day = cal.component(.day, from: now)

        guard let url = URL(string: "https://api.caltrain.app/v1/caltrain/schedule?date=\(year)-\(month)-\(day)") else { return }

        URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            guard let self = self, let data = data, error == nil else { return }
            guard let response = try? JSONDecoder().decode(ScheduleResponse.self, from: data) else { return }
            self.cachedTrains = response.data.trains
            DispatchQueue.main.async { self.updateDisplay() }
        }.resume()
    }

    private func fetchActiveTrains() {
        guard let url = URL(string: "https://api.caltrain.app/v1/caltrain/trains/active") else { return }

        URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            guard let self = self, let data = data, error == nil else { return }
            guard let response = try? JSONDecoder().decode(ActiveTrainsResponse.self, from: data) else { return }
            var map: [Int: Train] = [:]
            for train in response.data {
                map[train.number] = train
            }
            self.activeTrains = map
            DispatchQueue.main.async { self.updateDisplay() }
        }.resume()
    }

    private func updateDisplay() {
        let now = Date()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let fallbackFormatter = ISO8601DateFormatter()
        fallbackFormatter.formatOptions = [.withInternetDateTime]

        var nextDeparture: Date?
        var nextTrainType: String = "Local"

        for train in cachedTrains {
            guard let stop = train.stops.first(where: { $0.station == selectedStation }) else { continue }
            guard isTrainInDirection(train) else { continue }

            let effectiveStop: Stop
            if let activeTrain = activeTrains[train.number],
               let activeStop = activeTrain.stops.first(where: { $0.station == selectedStation }) {
                effectiveStop = activeStop
            } else {
                effectiveStop = stop
            }

            let depDate: Date
            if let dateStr = effectiveStop.estimatedDepartureDate,
               let d = formatter.date(from: dateStr) ?? fallbackFormatter.date(from: dateStr) {
                depDate = d
            } else if let d = scheduledDate(effectiveStop.scheduledDepartureTime, on: now) {
                depDate = d
            } else {
                continue
            }
            guard depDate > now else { continue }

            if nextDeparture == nil || depDate < nextDeparture! {
                nextDeparture = depDate
                nextTrainType = train.type
            }
        }

        let arrow = isNorthbound ? "↑" : "↓"
        let font = NSFont.menuBarFont(ofSize: 0)
        let attributed = NSMutableAttributedString()

        attributed.append(NSAttributedString(string: "\(arrow) ", attributes: [
            .foregroundColor: NSColor.labelColor,
            .font: font,
        ]))

        if let dep = nextDeparture {
            let displayFormatter = DateFormatter()
            displayFormatter.dateFormat = "h:mm"
            let timeStr = displayFormatter.string(from: dep)

            let bgColor: NSColor?
            switch nextTrainType {
            case "Bullet": bgColor = NSColor(red: 0xDA/255.0, green: 0x29/255.0, blue: 0x1C/255.0, alpha: 1.0)
            case "Limited": bgColor = NSColor(red: 0x00/255.0, green: 0x66/255.0, blue: 0x80/255.0, alpha: 1.0)
            default: bgColor = nil
            }

            if let bg = bgColor {
                let pill = makePillImage(text: timeStr, font: font, backgroundColor: bg)
                let attachment = NSTextAttachment()
                attachment.image = pill
                let baselineOffset = (font.capHeight - pill.size.height) / 2.0
                let attachStr = NSMutableAttributedString(attachment: attachment)
                attachStr.addAttribute(.baselineOffset, value: baselineOffset, range: NSRange(location: 0, length: attachStr.length))
                attributed.append(attachStr)
            } else {
                attributed.append(NSAttributedString(string: timeStr, attributes: [
                    .foregroundColor: NSColor.labelColor,
                    .font: font,
                ]))
            }
        } else {
            attributed.append(NSAttributedString(string: "--:--", attributes: [
                .foregroundColor: NSColor.labelColor,
                .font: font,
            ]))
        }

        statusItem.button?.attributedTitle = attributed
    }

    private func makePillImage(text: String, font: NSFont, backgroundColor: NSColor) -> NSImage {
        let hPad: CGFloat = 4.0
        let vPad: CGFloat = 1.0
        let cornerRadius: CGFloat = 3.0

        let textAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
        ]
        let textSize = (text as NSString).size(withAttributes: textAttrs)
        let pillSize = NSSize(width: textSize.width + hPad * 2, height: textSize.height + vPad * 2)

        let image = NSImage(size: pillSize, flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
            backgroundColor.setFill()
            path.fill()

            let textRect = NSRect(
                x: hPad,
                y: vPad,
                width: textSize.width,
                height: textSize.height
            )
            (text as NSString).draw(in: textRect, withAttributes: textAttrs)
            return true
        }
        image.isTemplate = false
        return image
    }

    // Parse a clock time like "4:37 AM" into a Date on the given day, local time.
    private func scheduledDate(_ time: String, on day: Date) -> Date? {
        let cal = Calendar.current
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "h:mm a"
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")
        guard let parsed = timeFormatter.date(from: time) else { return nil }
        let t = cal.dateComponents([.hour, .minute], from: parsed)
        return cal.date(bySettingHour: t.hour ?? 0, minute: t.minute ?? 0, second: 0, of: day)
    }

    private func isTrainInDirection(_ train: Train) -> Bool {
        guard let lastStop = train.stops.last else { return false }
        let lastStation = lastStop.station

        if isNorthbound {
            return northernTerminals.contains(where: { lastStation.contains($0) })
        } else {
            return southernTerminals.contains(where: { lastStation.contains($0) })
        }
    }
}

// Kill any existing instances before starting
let myPID = ProcessInfo.processInfo.processIdentifier
let task = Process()
task.launchPath = "/usr/bin/pgrep"
task.arguments = ["-f", "caltrain-menubar"]
let pipe = Pipe()
task.standardOutput = pipe
try? task.run()
task.waitUntilExit()
let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
for line in output.split(separator: "\n") {
    if let pid = Int32(line.trimmingCharacters(in: .whitespaces)), pid != myPID {
        kill(pid, SIGKILL)
    }
}

let app = NSApplication.shared
let delegate = CaltrainMenuBar()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
