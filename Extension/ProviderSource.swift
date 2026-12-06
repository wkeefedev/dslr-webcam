// SPDX-License-Identifier: GPL-3.0-or-later
import CoreMediaIO
import Foundation

/// Camera extension provider: publishes the single DSLRCam device.
final class ProviderSource: NSObject, CMIOExtensionProviderSource {
  private(set) var provider: CMIOExtensionProvider!
  private var deviceSource: DeviceSource!

  init(clientQueue: DispatchQueue?) {
    super.init()
    provider = CMIOExtensionProvider(source: self, clientQueue: clientQueue)
    deviceSource = DeviceSource(localizedName: "DSLRCam")
    do {
      try provider.addDevice(deviceSource.device)
    } catch {
      fatalError("cannot add device: \(error)")  // only fails on programmer error
    }
  }

  func connect(to client: CMIOExtensionClient) throws {}

  func disconnect(from client: CMIOExtensionClient) {}

  var availableProperties: Set<CMIOExtensionProperty> { [.providerManufacturer] }

  func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws
    -> CMIOExtensionProviderProperties
  {
    let props = CMIOExtensionProviderProperties(dictionary: [:])
    if properties.contains(.providerManufacturer) { props.manufacturer = "DSLRCam" }
    return props
  }

  func setProviderProperties(_ providerProperties: CMIOExtensionProviderProperties) throws {}
}
