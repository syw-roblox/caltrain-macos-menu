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
    private var homeStation: String? {
        get { UserDefaults.standard.string(forKey: "homeStation") }
        set { UserDefaults.standard.set(newValue, forKey: "homeStation") }
    }
    private var officeStation: String? {
        get { UserDefaults.standard.string(forKey: "officeStation") }
        set { UserDefaults.standard.set(newValue, forKey: "officeStation") }
    }

    private let homeSymbol = "house.fill"
    private let officeSymbol = "building.2.fill"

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
        updateStationDisplay()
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

        // Reserve icon-column width so trailing markers align to the same right edge.
        var labels = stations
        if let home = homeStation { labels.append("Home (\(home))") }
        if let office = officeStation { labels.append("Office (\(office))") }
        let maxText = labels.map(textWidth).max() ?? 120
        let rowWidth = ceil(maxText) + MenuRowView.leftInset + MenuRowView.trailingInset

        if let home = homeStation {
            menu.addItem(rowItem(text: "Home (\(home))", checked: false, trailing: symbolImage(homeSymbol), width: rowWidth) { [weak self] in
                self?.switchToStation(home)
            })
        }
        if let office = officeStation {
            menu.addItem(rowItem(text: "Office (\(office))", checked: false, trailing: symbolImage(officeSymbol), width: rowWidth) { [weak self] in
                self?.switchToStation(office)
            })
        }
        if homeStation != nil || officeStation != nil {
            menu.addItem(NSMenuItem.separator())
        }

        for station in stations {
            let trailing: NSImage?
            if station == homeStation {
                trailing = symbolImage(homeSymbol)
            } else if station == officeStation {
                trailing = symbolImage(officeSymbol)
            } else {
                trailing = nil
            }
            menu.addItem(rowItem(text: station, checked: station == selectedStation, trailing: trailing, width: rowWidth) { [weak self] in
                self?.switchToStation(station)
            })
        }

        menu.addItem(NSMenuItem.separator())

        let setHome = NSMenuItem(title: "Set Home", action: nil, keyEquivalent: "")
        setHome.image = symbolImage(homeSymbol)
        let setHomeMenu = NSMenu()
        setHomeMenu.addItem(makeStationPicker(current: homeStation) { [weak self] index in
            guard let self = self else { return }
            self.homeStation = self.stations[index]
            self.stationItem.menu?.cancelTracking()
            self.updateStationDisplay()
            self.buildStationMenu()
        })
        setHome.submenu = setHomeMenu
        menu.addItem(setHome)

        let setOffice = NSMenuItem(title: "Set Office", action: nil, keyEquivalent: "")
        setOffice.image = symbolImage(officeSymbol)
        let setOfficeMenu = NSMenu()
        setOfficeMenu.addItem(makeStationPicker(current: officeStation) { [weak self] index in
            guard let self = self else { return }
            self.officeStation = self.stations[index]
            self.stationItem.menu?.cancelTracking()
            self.updateStationDisplay()
            self.buildStationMenu()
        })
        setOffice.submenu = setOfficeMenu
        menu.addItem(setOffice)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        stationItem.menu = menu
    }

    private func rowItem(text: String, checked: Bool, trailing: NSImage?, width: CGFloat, onClick: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem()
        item.view = MenuRowView(text: text, checked: checked, trailing: trailing, width: width) { [weak self] in
            self?.stationItem.menu?.cancelTracking()
            onClick()
        }
        return item
    }

    private func textWidth(_ s: String) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: NSFont.menuFont(ofSize: 0)]).width
    }

    private func symbolImage(_ name: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }

    // A single menu item holding a height-capped, scrollable list of every station.
    // Standard submenus would grow to the full station count; this keeps the picker compact.
    private func makeStationPicker(current: String?, onSelect: @escaping (Int) -> Void) -> NSMenuItem {
        let maxVisibleRows = 12
        let width = ceil(stations.map(textWidth).max() ?? 160) + MenuRowView.leftInset + MenuRowView.trailingInset

        let contentHeight = CGFloat(stations.count) * MenuRowView.rowHeight
        let visibleHeight = min(contentHeight, CGFloat(maxVisibleRows) * MenuRowView.rowHeight)

        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: visibleHeight))
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false

        let docView = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: contentHeight))
        for (index, station) in stations.enumerated() {
            let row = MenuRowView(text: station, checked: station == current, trailing: nil, width: width) {
                onSelect(index)
            }
            row.frame = NSRect(x: 0, y: CGFloat(index) * MenuRowView.rowHeight, width: width, height: MenuRowView.rowHeight)
            docView.addSubview(row)
        }
        scrollView.documentView = docView

        let item = NSMenuItem()
        item.view = scrollView
        return item
    }

    private func switchToStation(_ station: String) {
        selectedStation = station
        updateStationDisplay()
        buildStationMenu()
        fetchSchedule()
        fetchActiveTrains()
    }

    private func updateStationDisplay() {
        guard let button = stationItem.button else { return }
        button.title = selectedStation
        if selectedStation == homeStation {
            button.image = symbolImage(homeSymbol)
        } else if selectedStation == officeStation {
            button.image = symbolImage(officeSymbol)
        } else {
            button.image = nil
        }
        button.imagePosition = .imageLeading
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

// Top-left origin so station rows lay out top to bottom.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// Custom menu row: padded checkmark on the left, station text, optional icon on the far right.
// Native NSMenuItem can only place its image on the left and won't re-tint an attributed-title
// icon on highlight, so the row is drawn by hand to right-align the icon and tint it on hover.
final class MenuRowView: NSView {
    static let rowHeight: CGFloat = 22
    static let leftPad: CGFloat = 14
    static let checkColumn: CGFloat = 16
    static let iconSize: CGFloat = 13
    static let iconGap: CGFloat = 18
    static let rightPad: CGFloat = 12
    static var leftInset: CGFloat { leftPad + checkColumn }
    static var trailingInset: CGFloat { iconGap + iconSize + rightPad }

    private let text: String
    private let checked: Bool
    private let trailing: NSImage?
    private let onClick: () -> Void
    private var hovering = false
    private var tracking: NSTrackingArea?

    init(text: String, checked: Bool, trailing: NSImage?, width: CGFloat, onClick: @escaping () -> Void) {
        self.text = text
        self.checked = checked
        self.trailing = trailing
        self.onClick = onClick
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: MenuRowView.rowHeight))
    }

    required init?(coder: NSCoder) { fatalError("not implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking = tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func mouseUp(with event: NSEvent) { onClick() }

    override func draw(_ dirtyRect: NSRect) {
        let font = NSFont.menuFont(ofSize: 0)
        let fg: NSColor = hovering ? .selectedMenuItemTextColor : .labelColor

        if hovering {
            NSColor.selectedContentBackgroundColor.setFill()
            bounds.fill()
        }

        let midY = bounds.height / 2
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fg]

        if checked {
            let check = "✓" as NSString
            let size = check.size(withAttributes: attrs)
            check.draw(at: NSPoint(x: MenuRowView.leftPad, y: midY - size.height / 2), withAttributes: attrs)
        }

        let title = text as NSString
        let size = title.size(withAttributes: attrs)
        title.draw(at: NSPoint(x: MenuRowView.leftInset, y: midY - size.height / 2), withAttributes: attrs)

        if let icon = trailing {
            let rect = NSRect(x: bounds.width - MenuRowView.rightPad - MenuRowView.iconSize,
                              y: midY - MenuRowView.iconSize / 2,
                              width: MenuRowView.iconSize, height: MenuRowView.iconSize)
            tinted(icon, fg).draw(in: rect)
        }
    }

    // Fill the glyph with the row's text color so it matches the label and inverts on hover.
    private func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        let out = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        return out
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
