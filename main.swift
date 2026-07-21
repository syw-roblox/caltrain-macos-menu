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
    let estimatedDepartureDate: String?
}

struct ActiveTrainsResponse: Codable {
    let data: [Train]
}

private struct StationDeparture {
    let train: Train
    let scheduledDate: Date
    let departureDate: Date
    let isNorthbound: Bool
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

        menu.autoenablesItems = false

        if let home = homeStation {
            menu.addItem(quickStationItem(title: "Home (\(home))", station: home, image: symbolImage(homeSymbol)))
        }
        if let office = officeStation {
            menu.addItem(quickStationItem(title: "Office (\(office))", station: office, image: symbolImage(officeSymbol)))
        }
        if homeStation != nil || officeStation != nil {
            menu.addItem(NSMenuItem.separator())
        }

        for station in stations {
            let item = stationMenuItem(title: station, station: station, checked: station == selectedStation)
            if station == homeStation {
                item.image = symbolImage(homeSymbol)
            } else if station == officeStation {
                item.image = symbolImage(officeSymbol)
            }
            menu.addItem(item)
        }

        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        stationItem.menu = menu
    }

    private func quickStationItem(title: String, station: String, image: NSImage?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(selectStation(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = station
        item.image = image
        item.state = station == selectedStation ? .on : .off
        item.isEnabled = true
        return item
    }

    private func stationMenuItem(title: String, station: String, checked: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.state = checked ? .on : .off
        item.isEnabled = true
        item.submenu = scheduleMenu(for: station)
        return item
    }

    private func scheduleMenu(for station: String) -> NSMenu {
        let menu = NSMenu(title: station)
        menu.autoenablesItems = false

        let departures = stationDepartures(for: station, now: Date())
        let incoming = departures.filter { $0.departureDate >= Date() }.prefix(8)
        let departed = departures.filter { $0.departureDate < Date() }.reversed().prefix(5)

        addScheduleSection(title: "Incoming", departures: Array(incoming), to: menu)
        menu.addItem(NSMenuItem.separator())
        addScheduleSection(title: "Departed", departures: Array(departed), to: menu)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(stationActionItem(title: "Use This Station", action: #selector(selectStation(_:)), station: station, image: nil, checked: station == selectedStation))
        menu.addItem(stationActionItem(title: "Set as Home", action: #selector(setHomeStation(_:)), station: station, image: symbolImage(homeSymbol), checked: station == homeStation))
        menu.addItem(stationActionItem(title: "Set as Office", action: #selector(setOfficeStation(_:)), station: station, image: symbolImage(officeSymbol), checked: station == officeStation))
        return menu
    }

    private func stationActionItem(title: String, action: Selector, station: String, image: NSImage?, checked: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = station
        item.image = image
        item.state = checked ? .on : .off
        item.isEnabled = true
        return item
    }

    private func addScheduleSection(title: String, departures: [StationDeparture], to menu: NSMenu) {
        let heading = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        heading.isEnabled = false
        menu.addItem(heading)

        if departures.isEmpty {
            let empty = NSMenuItem(title: "No scheduled trains", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            empty.indentationLevel = 1
            menu.addItem(empty)
            return
        }

        for departure in departures {
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.attributedTitle = scheduleTitle(for: departure)
            item.indentationLevel = 1
            item.isEnabled = true
            menu.addItem(item)
        }
    }

    private func scheduleTitle(for departure: StationDeparture) -> NSAttributedString {
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "h:mm a"
        let arrow = departure.isNorthbound ? "↑" : "↓"
        let type = displayName(forTrainType: departure.train.type)
        let delay = max(0, Int(departure.departureDate.timeIntervalSince(departure.scheduledDate) / 60.0))
        let delayText = delay > 0 ? "  +\(delay) min" : ""
        let title = "\(arrow)  \(timeFormatter.string(from: departure.departureDate))  \(departure.train.number)  \(type)\(delayText)"
        let attributed = NSMutableAttributedString(string: title, attributes: [
            .font: NSFont.menuFont(ofSize: 0),
            .foregroundColor: NSColor.labelColor,
        ])

        if let color = color(forTrainType: departure.train.type), let range = title.range(of: type) {
            attributed.addAttributes([
                .foregroundColor: color,
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold),
            ], range: NSRange(range, in: title))
        }
        return attributed
    }

    private func stationDepartures(for station: String, now: Date) -> [StationDeparture] {
        cachedTrains.compactMap { train in
            guard let stop = train.stops.first(where: { stationsMatch($0.station, station) }),
                  let scheduled = scheduledDate(stop.scheduledDepartureTime, on: now),
                  let isNorthbound = trainDirection(train) else { return nil }

            let liveStop = activeTrains[train.number]?.stops.first(where: { stationsMatch($0.station, station) })
            let effectiveStop = liveStop ?? stop
            let departure = estimatedDate(from: effectiveStop) ?? scheduled
            return StationDeparture(
                train: train,
                scheduledDate: scheduled,
                departureDate: departure,
                isNorthbound: isNorthbound
            )
        }.sorted { $0.departureDate < $1.departureDate }
    }

    @objc private func selectStation(_ sender: NSMenuItem) {
        guard let station = sender.representedObject as? String else { return }
        switchToStation(station)
    }

    @objc private func setHomeStation(_ sender: NSMenuItem) {
        guard let station = sender.representedObject as? String else { return }
        homeStation = station
        updateStationDisplay()
        buildStationMenu()
    }

    @objc private func setOfficeStation(_ sender: NSMenuItem) {
        guard let station = sender.representedObject as? String else { return }
        officeStation = station
        updateStationDisplay()
        buildStationMenu()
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
        let contentWidth = ceil(stations.map(textWidth).max() ?? 160) + MenuRowView.leftInset + MenuRowView.trailingInset
        let scrollerWidth = NSScroller.scrollerWidth(for: NSControl.ControlSize.mini, scrollerStyle: NSScroller.Style.legacy)

        let contentHeight = CGFloat(stations.count) * MenuRowView.rowHeight
        let visibleHeight = min(contentHeight, CGFloat(maxVisibleRows) * MenuRowView.rowHeight)

        let hoverCoordinator = MenuHoverCoordinator()
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: contentWidth + scrollerWidth, height: visibleHeight))
        scrollView.scrollerStyle = NSScroller.Style.legacy
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = false
        scrollView.drawsBackground = false
        scrollView.verticalScroller?.controlSize = NSControl.ControlSize.mini
        if let scroller = scrollView.verticalScroller {
            let thinScroller = MenuScroller(frame: scroller.frame)
            thinScroller.controlSize = NSControl.ControlSize.mini
            thinScroller.hoverCoordinator = hoverCoordinator
            scrollView.verticalScroller = thinScroller
        }

        let docView = FlippedView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: contentHeight))
        for (index, station) in stations.enumerated() {
            let row = MenuRowView(text: station, checked: station == current, trailing: nil, width: contentWidth, hoverCoordinator: hoverCoordinator) {
                onSelect(index)
            }
            row.frame = NSRect(x: 0, y: CGFloat(index) * MenuRowView.rowHeight, width: contentWidth, height: MenuRowView.rowHeight)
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
        let icon: NSImage?
        if selectedStation == homeStation {
            icon = symbolImage(homeSymbol)
        } else if selectedStation == officeStation {
            icon = symbolImage(officeSymbol)
        } else {
            icon = nil
        }
        button.image = icon
        button.imagePosition = icon == nil ? .noImage : .imageLeading
        // Leading space gives the icon a gap from the name; imageLeading leaves none.
        button.title = icon == nil ? selectedStation : " \(selectedStation)"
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
            DispatchQueue.main.async {
                self.cachedTrains = response.data.trains
                self.buildStationMenu()
                self.updateDisplay()
            }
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
            DispatchQueue.main.async {
                self.activeTrains = map
                self.buildStationMenu()
                self.updateDisplay()
            }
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
            guard let stop = train.stops.first(where: { stationsMatch($0.station, selectedStation) }) else { continue }
            guard isTrainInDirection(train) else { continue }

            let effectiveStop: Stop
            if let activeTrain = activeTrains[train.number],
               let activeStop = activeTrain.stops.first(where: { stationsMatch($0.station, selectedStation) }) {
                effectiveStop = activeStop
            } else {
                effectiveStop = stop
            }

            let depDate: Date
            if let d = estimatedDate(from: effectiveStop, formatter: formatter, fallbackFormatter: fallbackFormatter) {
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

            let bgColor = color(forTrainType: nextTrainType)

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
        guard let date = cal.date(bySettingHour: t.hour ?? 0, minute: t.minute ?? 0, second: 0, of: day) else { return nil }
        if (t.hour ?? 0) < 3 {
            return cal.date(byAdding: .day, value: 1, to: date)
        }
        return date
    }

    private func estimatedDate(from stop: Stop) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fallbackFormatter = ISO8601DateFormatter()
        fallbackFormatter.formatOptions = [.withInternetDateTime]
        return estimatedDate(from: stop, formatter: formatter, fallbackFormatter: fallbackFormatter)
    }

    private func estimatedDate(from stop: Stop, formatter: ISO8601DateFormatter, fallbackFormatter: ISO8601DateFormatter) -> Date? {
        guard let date = stop.estimatedDepartureDate else { return nil }
        return formatter.date(from: date) ?? fallbackFormatter.date(from: date)
    }

    private func stationsMatch(_ first: String, _ second: String) -> Bool {
        func normalized(_ station: String) -> String {
            station.lowercased()
                .replacingOccurrences(of: ".", with: "")
                .replacingOccurrences(of: " transit center", with: "")
        }
        return normalized(first) == normalized(second)
    }

    private func displayName(forTrainType type: String) -> String {
        type.lowercased().contains("bullet") ? "Baby Bullet" : type
    }

    private func color(forTrainType type: String) -> NSColor? {
        let normalized = type.lowercased()
        if normalized.contains("bullet") {
            return NSColor(red: 0xDA/255.0, green: 0x29/255.0, blue: 0x1C/255.0, alpha: 1.0)
        }
        if normalized == "limited" {
            return NSColor(red: 0x00/255.0, green: 0x66/255.0, blue: 0x80/255.0, alpha: 1.0)
        }
        return nil
    }

    private func trainDirection(_ train: Train) -> Bool? {
        guard let lastStation = train.stops.last?.station else { return nil }
        if northernTerminals.contains(where: { lastStation.contains($0) }) { return true }
        if southernTerminals.contains(where: { lastStation.contains($0) }) { return false }
        return nil
    }

    private func isTrainInDirection(_ train: Train) -> Bool {
        trainDirection(train) == isNorthbound
    }
}

// Top-left origin so station rows lay out top to bottom.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class MenuHoverCoordinator {
    weak var hoveredRow: MenuRowView?
    private(set) var isSuspended = false

    func enter(_ row: MenuRowView) {
        guard !isSuspended else { return }
        if hoveredRow !== row {
            hoveredRow?.setHovering(false)
            hoveredRow = row
        }
        row.setHovering(true)
    }

    func exit(_ row: MenuRowView) {
        guard hoveredRow === row else { return }
        row.setHovering(false)
        hoveredRow = nil
    }

    func suspend() {
        isSuspended = true
        hoveredRow?.setHovering(false)
        hoveredRow = nil
    }

    func resume() {
        isSuspended = false
    }
}

final class MenuScroller: NSScroller {
    weak var hoverCoordinator: MenuHoverCoordinator?

    override func mouseDown(with event: NSEvent) {
        hoverCoordinator?.suspend()
        super.mouseDown(with: event)
        hoverCoordinator?.resume()
    }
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
    private let hoverCoordinator: MenuHoverCoordinator
    private var hovering = false
    private var tracking: NSTrackingArea?

    init(text: String, checked: Bool, trailing: NSImage?, width: CGFloat, hoverCoordinator: MenuHoverCoordinator, onClick: @escaping () -> Void) {
        self.text = text
        self.checked = checked
        self.trailing = trailing
        self.hoverCoordinator = hoverCoordinator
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

    override func mouseEntered(with event: NSEvent) { hoverCoordinator.enter(self) }
    override func mouseExited(with event: NSEvent) { hoverCoordinator.exit(self) }
    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point), !hoverCoordinator.isSuspended { onClick() }
    }

    func setHovering(_ hovering: Bool) {
        guard self.hovering != hovering else { return }
        self.hovering = hovering
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let font = NSFont.menuFont(ofSize: 0)
        let fg: NSColor = hovering ? .selectedMenuItemTextColor : .labelColor

        if hovering {
            let highlight = bounds.insetBy(dx: 4, dy: 0)
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: highlight, xRadius: 4, yRadius: 4).fill()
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
