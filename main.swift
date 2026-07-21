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

private struct ScheduleRow {
    let arrow: String
    let trainNumber: String
    let time: String
    let trainColor: NSColor?
    let delay: String?
}

private struct ScheduleColumn {
    let incoming: [ScheduleRow]
    let departed: [ScheduleRow]
}

class CaltrainMenuBar: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var stationItem: NSStatusItem!
    private var isNorthbound = true
    private var cachedTrains: [Train] = []
    private var activeTrains: [Int: Train] = [:]
    private var stationForScheduleMenu: [ObjectIdentifier: String] = [:]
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
    private let scheduleTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter
    }()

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

        stationForScheduleMenu.removeAll(keepingCapacity: true)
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
        let submenu = NSMenu(title: station)
        submenu.delegate = self
        let placeholder = NSMenuItem(title: "Loading Schedule…", action: nil, keyEquivalent: "")
        placeholder.isEnabled = false
        submenu.addItem(placeholder)
        stationForScheduleMenu[ObjectIdentifier(submenu)] = station
        item.submenu = submenu
        return item
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard let station = stationForScheduleMenu[ObjectIdentifier(menu)] else { return }
        populateScheduleMenu(menu, for: station)
    }

    private func populateScheduleMenu(_ menu: NSMenu, for station: String) {
        menu.removeAllItems()
        menu.autoenablesItems = false

        let now = Date()
        let departures = stationDepartures(for: station, now: now)
        let northbound = scheduleColumn(from: departures.filter(\.isNorthbound), now: now)
        let southbound = scheduleColumn(from: departures.filter { !$0.isNorthbound }, now: now)
        let scheduleItem = NSMenuItem()
        scheduleItem.view = scheduleView(northbound: northbound, southbound: southbound)
        menu.addItem(scheduleItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(stationActionItem(title: "Select Station", action: #selector(selectStation(_:)), station: station, image: nil, checked: station == selectedStation))
        menu.addItem(stationActionItem(title: "Set as Home", action: #selector(setHomeStation(_:)), station: station, image: symbolImage(homeSymbol), checked: station == homeStation))
        menu.addItem(stationActionItem(title: "Set as Office", action: #selector(setOfficeStation(_:)), station: station, image: symbolImage(officeSymbol), checked: station == officeStation))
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

    private func scheduleColumn(from departures: [StationDeparture], now: Date) -> ScheduleColumn {
        let incoming = departures.filter { $0.departureDate >= now }.map(scheduleRow)
        let departed = departures.filter { $0.departureDate < now }.suffix(3).map(scheduleRow)
        return ScheduleColumn(
            incoming: incoming,
            departed: departed
        )
    }

    private func scheduleRow(for departure: StationDeparture) -> ScheduleRow {
        let delay = max(0, Int(departure.departureDate.timeIntervalSince(departure.scheduledDate) / 60.0))
        return ScheduleRow(
            arrow: departure.isNorthbound ? "↑" : "↓",
            trainNumber: String(departure.train.number),
            time: scheduleTimeFormatter.string(from: departure.departureDate),
            trainColor: color(forTrainType: departure.train.type),
            delay: delay > 0 ? "+\(delay) min" : nil
        )
    }

    private func scheduleView(northbound: ScheduleColumn, southbound: ScheduleColumn) -> NSView {
        let content = ScheduleColumnsView(northbound: northbound, southbound: southbound)
        let availableHeight = (NSScreen.main?.visibleFrame.height ?? 800) - 180
        let maximumHeight = max(240, min(520, availableHeight))
        guard content.frame.height > maximumHeight else { return content }

        let scrollerWidth = NSScroller.scrollerWidth(for: NSControl.ControlSize.mini, scrollerStyle: NSScroller.Style.legacy)
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: content.frame.width + scrollerWidth, height: maximumHeight))
        scrollView.scrollerStyle = NSScroller.Style.legacy
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = false
        scrollView.drawsBackground = false
        scrollView.verticalScroller?.controlSize = NSControl.ControlSize.mini
        scrollView.documentView = content
        return scrollView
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
        rebuildStationMenuAfterTracking()
    }

    @objc private func setOfficeStation(_ sender: NSMenuItem) {
        guard let station = sender.representedObject as? String else { return }
        officeStation = station
        updateStationDisplay()
        rebuildStationMenuAfterTracking()
    }

    private func symbolImage(_ name: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }

    private func switchToStation(_ station: String) {
        selectedStation = station
        updateStationDisplay()
        updateDisplay()
        rebuildStationMenuAfterTracking()
    }

    private func rebuildStationMenuAfterTracking() {
        stationItem.menu?.cancelTracking()
        DispatchQueue.main.async { [weak self] in
            self?.buildStationMenu()
        }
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

private final class ScheduleColumnsView: NSView {
    private struct ColumnMetrics {
        let width: CGFloat
        let numberWidth: CGFloat
    }

    private static let horizontalPadding: CGFloat = 14
    private static let verticalPadding: CGFloat = 8
    private static let columnGap: CGFloat = 18
    private static let headerHeight: CGFloat = 26
    private static let sectionHeight: CGFloat = 20
    private static let rowHeight: CGFloat = 20
    private static let sectionGap: CGFloat = 6
    private static let elementGap: CGFloat = 8
    private static let numberHorizontalPadding: CGFloat = 5
    private static let numberVerticalPadding: CGFloat = 1
    private static let rowFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    private static let numberFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .semibold)

    private let northbound: ScheduleColumn
    private let southbound: ScheduleColumn
    private let northboundMetrics: ColumnMetrics
    private let southboundMetrics: ColumnMetrics

    override var isFlipped: Bool { true }

    init(northbound: ScheduleColumn, southbound: ScheduleColumn) {
        self.northbound = northbound
        self.southbound = southbound
        northboundMetrics = ScheduleColumnsView.metrics(title: "Northbound ↑", column: northbound)
        southboundMetrics = ScheduleColumnsView.metrics(title: "Southbound ↓", column: southbound)

        let incomingCount = max(1, max(northbound.incoming.count, southbound.incoming.count))
        let departedCount = max(1, max(northbound.departed.count, southbound.departed.count))
        let width = ScheduleColumnsView.horizontalPadding * 2 + northboundMetrics.width + ScheduleColumnsView.columnGap + southboundMetrics.width
        let height = ScheduleColumnsView.verticalPadding * 2
            + ScheduleColumnsView.headerHeight
            + ScheduleColumnsView.sectionHeight * 2
            + ScheduleColumnsView.rowHeight * CGFloat(incomingCount + departedCount)
            + ScheduleColumnsView.sectionGap
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
    }

    required init?(coder: NSCoder) { fatalError("not implemented") }

    override func draw(_ dirtyRect: NSRect) {
        let leftX = Self.horizontalPadding
        let rightX = leftX + northboundMetrics.width + Self.columnGap
        var y = Self.verticalPadding

        drawHeading("Northbound ↑", x: leftX, y: y, width: northboundMetrics.width)
        drawHeading("Southbound ↓", x: rightX, y: y, width: southboundMetrics.width)
        y += Self.headerHeight

        drawSection("Incoming", x: leftX, y: y, width: northboundMetrics.width)
        drawSection("Incoming", x: rightX, y: y, width: southboundMetrics.width)
        y += Self.sectionHeight
        y = drawRows(northbound.incoming, southbound.incoming, y: y, leftX: leftX, rightX: rightX)
        y += Self.sectionGap

        drawSection("Departed", x: leftX, y: y, width: northboundMetrics.width)
        drawSection("Departed", x: rightX, y: y, width: southboundMetrics.width)
        y += Self.sectionHeight
        _ = drawRows(northbound.departed, southbound.departed, y: y, leftX: leftX, rightX: rightX)

        let dividerX = leftX + northboundMetrics.width + Self.columnGap / 2
        NSColor.separatorColor.setStroke()
        let divider = NSBezierPath()
        divider.move(to: NSPoint(x: dividerX, y: Self.verticalPadding))
        divider.line(to: NSPoint(x: dividerX, y: bounds.height - Self.verticalPadding))
        divider.lineWidth = 1
        divider.stroke()
    }

    private func drawRows(_ left: [ScheduleRow], _ right: [ScheduleRow], y: CGFloat, leftX: CGFloat, rightX: CGFloat) -> CGFloat {
        let count = max(1, max(left.count, right.count))
        for index in 0..<count {
            if index < left.count {
                drawRow(left[index], x: leftX, y: y + CGFloat(index) * Self.rowHeight, metrics: northboundMetrics)
            } else if left.isEmpty && index == 0 {
                drawEmpty(x: leftX, y: y, width: northboundMetrics.width)
            }
            if index < right.count {
                drawRow(right[index], x: rightX, y: y + CGFloat(index) * Self.rowHeight, metrics: southboundMetrics)
            } else if right.isEmpty && index == 0 {
                drawEmpty(x: rightX, y: y, width: southboundMetrics.width)
            }
        }
        return y + CGFloat(count) * Self.rowHeight
    }

    private func drawRow(_ row: ScheduleRow, x: CGFloat, y: CGFloat, metrics: ColumnMetrics) {
        var currentX = x
        let arrow = NSAttributedString(string: row.arrow, attributes: [
            .font: Self.rowFont,
            .foregroundColor: NSColor.labelColor,
        ])
        draw(arrow, x: currentX, y: y, width: ceil(arrow.size().width), height: Self.rowHeight)
        currentX += ceil(arrow.size().width) + Self.elementGap

        let numberColor = row.trainColor == nil ? NSColor.labelColor : NSColor.white
        let number = NSAttributedString(string: row.trainNumber, attributes: [
            .font: Self.numberFont,
            .foregroundColor: numberColor,
        ])
        let numberSize = number.size()
        if let color = row.trainColor {
            let pill = NSRect(
                x: currentX,
                y: y + floor((Self.rowHeight - numberSize.height - Self.numberVerticalPadding * 2) / 2),
                width: ceil(numberSize.width) + Self.numberHorizontalPadding * 2,
                height: ceil(numberSize.height) + Self.numberVerticalPadding * 2
            )
            color.setFill()
            NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
            draw(number, x: pill.minX + Self.numberHorizontalPadding, y: y, width: numberSize.width, height: Self.rowHeight)
        } else {
            draw(number, x: currentX + Self.numberHorizontalPadding, y: y, width: numberSize.width, height: Self.rowHeight)
        }
        currentX += metrics.numberWidth + Self.elementGap

        let time = NSAttributedString(string: row.time, attributes: [
            .font: Self.rowFont,
            .foregroundColor: NSColor.labelColor,
        ])
        draw(time, x: currentX, y: y, width: ceil(time.size().width), height: Self.rowHeight)
        currentX += ceil(time.size().width)

        if let delay = row.delay {
            let delayText = NSAttributedString(string: delay, attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold),
                .foregroundColor: NSColor.systemRed,
            ])
            let remainingWidth = max(0, metrics.width - (currentX - x) - Self.elementGap)
            draw(delayText, x: currentX + Self.elementGap, y: y, width: remainingWidth, height: Self.rowHeight)
        }
    }

    private func drawEmpty(x: CGFloat, y: CGFloat, width: CGFloat) {
        let text = NSAttributedString(string: "No scheduled trains", attributes: [
            .font: NSFont.menuFont(ofSize: 0),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        draw(text, x: x, y: y, width: width, height: Self.rowHeight)
    }

    private func drawHeading(_ title: String, x: CGFloat, y: CGFloat, width: CGFloat) {
        let text = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ])
        draw(text, x: x, y: y, width: width, height: Self.headerHeight)
    }

    private func drawSection(_ title: String, x: CGFloat, y: CGFloat, width: CGFloat) {
        let text = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        draw(text, x: x, y: y, width: width, height: Self.sectionHeight)
    }

    private func draw(_ text: NSAttributedString, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        let textHeight = ceil(text.size().height)
        text.draw(in: NSRect(x: x, y: y + floor((height - textHeight) / 2), width: width, height: textHeight))
    }

    private static func metrics(title: String, column: ScheduleColumn) -> ColumnMetrics {
        let heading = (title as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold),
        ]).width
        let rows = column.incoming + column.departed
        let numberWidth = max(38, rows.map {
            ceil(($0.trainNumber as NSString).size(withAttributes: [.font: numberFont]).width) + numberHorizontalPadding * 2
        }.max() ?? 0)
        let rowWidth = rows.map { row in
            let arrowWidth = ceil((row.arrow as NSString).size(withAttributes: [.font: rowFont]).width)
            let timeWidth = ceil((row.time as NSString).size(withAttributes: [.font: rowFont]).width)
            let delayWidth = row.delay.map {
                elementGap + ceil(($0 as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)]).width)
            } ?? 0
            return arrowWidth + elementGap + numberWidth + elementGap + timeWidth + delayWidth
        }.max() ?? 0
        return ColumnMetrics(width: min(260, max(190, max(heading, rowWidth) + 4)), numberWidth: numberWidth)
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
