// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

@main
struct DSLRCamApp: App {
  @State private var client: ControlClient
  @State private var auto: AutoStart

  init() {
    let client = ControlClient()
    let auto = AutoStart()
    client.start()
    auto.start(client)
    _client = State(initialValue: client)
    _auto = State(initialValue: auto)
  }

  var body: some Scene {
    MenuBarExtra("DSLRCam", systemImage: client.isLive ? "camera.fill" : "camera") {
      Text(statusLine)
      if client.isLive {
        if !client.lens.isEmpty { Text(client.lens) }
        if !client.battery.isEmpty { Text("Battery \(client.battery)") }
      }
      if let left = auto.remaining {
        Text(
          "Turns off in \(Duration.seconds(left).formatted(.units(width: .abbreviated, maximumUnitCount: 2)))"
        )
      }
      if let error = client.lastError { Text("⚠︎ \(error)") }
      Divider()
      Button(client.live ? "Turn Camera Off" : "Turn Camera On") { client.setLive(!client.live) }
        .disabled(!client.connected)
      Button("Autofocus") { client.autofocus() }
        .keyboardShortcut("f")
        .disabled(!client.isLive)
      Divider()
      ForEach(ControlClient.pickers, id: \.0) { name, label in
        let setting = client.settings[name] ?? .init()
        Picker(
          "\(label): \(setting.value)",
          selection: Binding(get: { setting.value }, set: { client.set(name, $0) })
        ) {
          ForEach(setting.choices, id: \.self) { Text($0).tag($0) }
        }
        .disabled(!client.isLive || setting.choices.isEmpty)
      }
      Divider()
      Picker("Turn Off After", selection: $auto.offAfterHours) {
        ForEach([1, 2, 4], id: \.self) { Text("\($0) h").tag($0) }
        Text("Never").tag(0)
      }
      Toggle(
        "Launch at Login",
        isOn: Binding(get: { auto.launchAtLogin }, set: { auto.setLaunchAtLogin($0) }))
      Divider()
      Button("Quit DSLRCam") { NSApplication.shared.terminate(nil) }
        .keyboardShortcut("q")
    }
  }

  private var statusLine: String {
    guard client.connected else { return "OBS not running (or dslrcam plugin missing)" }
    switch client.state {
    case "live": return String(format: "Live · %.0f fps", client.fps)
    case "starting": return "Starting camera…"
    case "disconnected": return "Camera not connected"
    default: return "Camera off"
    }
  }
}
