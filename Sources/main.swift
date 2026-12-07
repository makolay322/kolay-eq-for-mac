import AppKit
import CoreAudio
import ServiceManagement
import UniformTypeIdentifiers

let profilesDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Kolay EQ for Mac/Profiles", isDirectory: true)

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let defaults = UserDefaults.standard
    let engine = Engine()
    var item: NSStatusItem!
    var errorText: String?
    let bassLabel = NSTextField(labelWithString: "")
    let bassSlider = NSSlider(value: 0, minValue: -12, maxValue: 12, target: nil, action: nil)
    let preampLabel = NSTextField(labelWithString: "")
    let preampSlider = NSSlider(value: 0, minValue: -20, maxValue: 20, target: nil, action: nil)
    var profile = Profile()

    var enabled: Bool {
        get { defaults.object(forKey: "enabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "enabled") }
    }
    var deviceUID: String? {
        get { defaults.string(forKey: "device") }
        set { defaults.set(newValue, forKey: "device") }
    }
    var profileName: String? {
        get { defaults.string(forKey: "profile") }
        set { defaults.set(newValue, forKey: "profile") }
    }
    var bass: Double {
        get { defaults.double(forKey: "bass") }
        set { defaults.set(newValue, forKey: "bass") }
    }
    var preamp: Double {
        get { defaults.double(forKey: "preamp") }
        set { defaults.set(newValue, forKey: "preamp") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? FileManager.default.createDirectory(at: profilesDir, withIntermediateDirectories: true)
        if deviceUID == nil {
            deviceUID = OutputDevice.defaultUID()
        }
        // Launch at login is enabled on first run; if turned off in the menu it stays off.
        if !defaults.bool(forKey: "loginConfigured") {
            do {
                try SMAppService.mainApp.register()
                defaults.set(true, forKey: "loginConfigured")
            } catch {
                log.error("launch at login: \(error.localizedDescription, privacy: .public)")
            }
        }
        log.notice("launch at login status: \(SMAppService.mainApp.status.rawValue)")

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "slider.vertical.3", accessibilityDescription: "Kolay EQ for Mac")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        bassSlider.target = self
        bassSlider.action = #selector(bassChanged)
        preampSlider.target = self
        preampSlider.action = #selector(preampChanged)
        profile = loadProfile()

        // Rebuild on device plug/unplug, sample rate change and wake from sleep.
        var devices = address(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devices, .main) { [weak self] _, _ in
            self?.sync()
        }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.sync() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            self?.engine.stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.sync() }
        }
        sync()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [engine] in
            log.notice("check: callbacks=\(engine.callbacks.pointee) peak=\(engine.peak.pointee)")
        }
    }

    func applicationWillTerminate(_ notification: Notification) { engine.stop() }

    /// Brings the engine in line with the settings; does nothing if already matching.
    func sync() {
        guard enabled, let target = OutputDevice.all().first(where: { $0.uid == deviceUID }) else {
            engine.stop()
            return
        }
        if engine.device == target { return }
        do {
            applyFilters(sampleRate: target.sampleRate)
            try engine.start(target)
            errorText = nil
        } catch {
            errorText = error.localizedDescription
            log.error("\(error.localizedDescription, privacy: .public)")
        }
    }

    func loadProfile() -> Profile {
        guard let name = profileName else { return Profile() }
        do {
            let url = profilesDir.appendingPathComponent(name + ".txt")
            return try Profile.parse(String(contentsOf: url, encoding: .utf8))
        } catch {
            alert(L("Could not load “\(name)”", "“\(name)” yüklenemedi"), error.localizedDescription)
            profileName = nil
            return Profile()
        }
    }

    func chain(_ sampleRate: Double? = nil) -> Chain {
        Chain(profile: profile, bass: bass, preamp: preamp,
              sampleRate: sampleRate ?? engine.device?.sampleRate ?? 48000)
    }

    func applyFilters(sampleRate: Double? = nil) {
        engine.processor.update(chain(sampleRate))
        showLabels()
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let status: String
        if !enabled { status = L("EQ is off", "EQ kapalı") }
        else if let errorText { status = errorText }
        else if let d = engine.device { status = "\(d.name) · \(Int(d.sampleRate / 1000)) kHz" }
        else { status = L("Selected output is not connected", "Seçili çıkış bağlı değil") }
        menu.addItem(withTitle: status, action: nil, keyEquivalent: "")
        add(menu, L("EQ enabled", "EQ açık"), #selector(toggleEnabled), checked: enabled)
        menu.addItem(.separator())

        let outputs = NSMenu()
        for d in OutputDevice.all() {
            add(outputs, d.name, #selector(chooseDevice), checked: d.uid == deviceUID).representedObject = d.uid
        }
        menu.addItem(withTitle: L("Output device", "Ses çıkışı"), action: nil, keyEquivalent: "").submenu = outputs

        let profiles = NSMenu()
        add(profiles, L("None (bass/preamp only)", "Yok (sadece bas/preamp)"), #selector(chooseProfile), checked: profileName == nil)
        profiles.addItem(.separator())
        for name in profileNames() {
            add(profiles, name, #selector(chooseProfile), checked: name == profileName).representedObject = name
        }
        profiles.addItem(.separator())
        add(profiles, L("Load parametric EQ…", "Parametrik EQ yükle…"), #selector(importProfiles))
        add(profiles, L("Open profile folder", "Profil klasörünü aç"), #selector(openFolder))
        menu.addItem(withTitle: "EQ: \(profileName ?? L("None", "Yok"))", action: nil, keyEquivalent: "").submenu = profiles
        menu.addItem(.separator())

        menu.addItem(sliderItem(bassLabel, bassSlider, value: bass))
        add(menu, L("Type bass value…", "Bas değerini yaz…"), #selector(typeBass))
        menu.addItem(sliderItem(preampLabel, preampSlider, value: preamp))
        add(menu, L("Type preamp value…", "Preamp değerini yaz…"), #selector(typePreamp))
        showLabels()
        menu.addItem(.separator())

        let languages = NSMenu()
        let current = defaults.string(forKey: "language") ?? "system"
        for (code, title) in [("system", L("System", "Sistem")), ("en", "English"), ("tr", "Türkçe")] {
            add(languages, title, #selector(chooseLanguage), checked: code == current).representedObject = code
        }
        menu.addItem(withTitle: L("Language", "Dil"), action: nil, keyEquivalent: "").submenu = languages
        add(menu, L("Launch at login", "Açılışta başlat"), #selector(toggleLogin),
            checked: SMAppService.mainApp.status == .enabled)
        add(menu, L("Quit Kolay EQ", "Kolay EQ'dan çık"), #selector(NSApplication.terminate(_:))).target = NSApp
    }

    func sliderItem(_ label: NSTextField, _ slider: NSSlider, value: Double) -> NSMenuItem {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 290, height: 52))
        label.frame = NSRect(x: 14, y: 30, width: 262, height: 17)
        slider.frame = NSRect(x: 14, y: 6, width: 262, height: 22)
        slider.doubleValue = value
        view.addSubview(label)
        view.addSubview(slider)
        let item = NSMenuItem()
        item.view = view
        return item
    }

    @discardableResult
    func add(_ menu: NSMenu, _ title: String, _ action: Selector, checked: Bool = false) -> NSMenuItem {
        let i = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        i.target = self
        i.state = checked ? .on : .off
        return i
    }

    func profileNames() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: profilesDir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension.lowercased() == "txt" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func showLabels() {
        let c = chain()
        bassLabel.stringValue = L("Bass", "Bas") + String(format: " (100 Hz): %+.1f dB", bass)
        preampLabel.stringValue = String(format: "Preamp: %+.1f dB", preamp)
            + String(format: L(" (total %.1f)", " (toplam %.1f)"), c.preampDB)
            + (c.mayClip ? L(" ⚠︎ may clip", " ⚠︎ kırpabilir") : "")
    }

    /// Clamps to the slider's range and rounds to 0.5 dB.
    func snap(_ value: Double, _ slider: NSSlider) -> Double {
        (max(slider.minValue, min(slider.maxValue, value)) * 2).rounded() / 2
    }

    func setBass(_ value: Double) {
        bass = snap(value, bassSlider)
        bassSlider.doubleValue = bass
        applyFilters()
    }

    func setPreamp(_ value: Double) {
        preamp = snap(value, preampSlider)
        preampSlider.doubleValue = preamp
        applyFilters()
    }

    @objc func bassChanged() { setBass(bassSlider.doubleValue) }
    @objc func preampChanged() { setPreamp(preampSlider.doubleValue) }

    @objc func typeBass() {
        ask(L("Bass boost (dB)", "Bas desteği (dB)"),
            L("From -12 to +12. LSC 100 Hz, Q 1.000.", "-12 ile +12 arası. LSC 100 Hz, Q 1.000."),
            current: bass, apply: setBass)
    }

    @objc func typePreamp() {
        ask("Preamp (dB)",
            L("From -20 to +20, added to the automatic preamp. Positive values may clip.",
              "-20 ile +20 arası, otomatik preamp'e eklenir. Artı değerler kırpabilir."),
            current: preamp, apply: setPreamp)
    }

    func ask(_ title: String, _ text: String, current: Double, apply: (Double) -> Void) {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        field.stringValue = String(format: "%g", current)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.accessoryView = field
        a.addButton(withTitle: L("Apply", "Uygula"))
        a.addButton(withTitle: L("Cancel", "Vazgeç"))
        a.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn,
           let v = Double(field.stringValue.replacingOccurrences(of: ",", with: ".")), v.isFinite {
            apply(v)
        }
    }

    @objc func chooseLanguage(_ sender: NSMenuItem) {
        defaults.set(sender.representedObject as? String, forKey: "language")
    }

    @objc func toggleEnabled() {
        enabled.toggle()
        sync()
    }

    @objc func chooseDevice(_ sender: NSMenuItem) {
        deviceUID = sender.representedObject as? String
        sync()
    }

    @objc func chooseProfile(_ sender: NSMenuItem) {
        profileName = sender.representedObject as? String
        profile = loadProfile()
        applyFilters()
    }

    @objc func importProfiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                _ = try Profile.parse(text)
                let name = url.deletingPathExtension().lastPathComponent
                try text.write(to: profilesDir.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
                profileName = name
            } catch {
                alert(L("Could not load “\(url.lastPathComponent)”", "“\(url.lastPathComponent)” yüklenemedi"), error.localizedDescription)
            }
        }
        profile = loadProfile()
        applyFilters()
    }

    @objc func openFolder() { NSWorkspace.shared.open(profilesDir) }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            alert(L("Could not change launch at login", "Açılışta başlatma değiştirilemedi"), error.localizedDescription)
        }
    }

    func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}

// `KolayEQ --test file.txt...` verifies the filters without touching any audio device.
if CommandLine.arguments.dropFirst().first == "--test" {
    var failed = false
    let rate = 48000.0
    for path in CommandLine.arguments.dropFirst(2) {
        do {
            let profile = try Profile.parse(String(contentsOfFile: path, encoding: .utf8))
            for bass in [0.0, 6.0] {
                let chain = Chain(profile: profile, bass: bass, sampleRate: rate)
                let processor = Processor()
                processor.update(chain)
                processor.prepare()
                // Feed sines and compare the measured gain with the theoretical curve.
                var worst = 0.0
                for f in [30.0, 100, 1000, 5000, 12000] {
                    processor.reset()
                    let n = 96000
                    let input = (0..<n).map { Float(0.5 * sin(2 * .pi * f * Double($0) / rate)) }
                    var output = [Float](repeating: 0, count: n)
                    processor.process(input, &output, frames: n, inStride: 1, outStride: 1, channel: 0)
                    let rms = output[(n / 2)...].reduce(0.0) { $0 + Double($1 * $1) } / Double(n / 2)
                    let measured = 20 * log10(rms.squareRoot() / (0.5 / 2.0.squareRoot()))
                    let expected = chain.preampDB + chain.biquads.reduce(0) { $0 + $1.magnitudeDB(f, sampleRate: rate) }
                    worst = max(worst, abs(measured - expected))
                }
                if worst > 0.1 { failed = true }
                print(String(format: "%@ bass %+.0f: %d filters, preamp %.1f dB, max error %.3f dB",
                             (path as NSString).lastPathComponent, bass, chain.biquads.count, chain.preampDB, worst))
            }
        } catch {
            failed = true
            print("\(path): \(error.localizedDescription)")
        }
    }
    exit(failed ? 1 : 0)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
