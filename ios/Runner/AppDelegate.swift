import AVFoundation
import CoreLocation
import Flutter
import UIKit

final class TripSfxBridge: NSObject {
  private var sessionConfigured = false
  private var players: [AVAudioPlayer] = []
  private var nextIndex = 0
  private let poolSize = 4

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.example.trip/sfx", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }
      switch call.method {
      case "playWav":
        guard let args = call.arguments as? [String: Any],
              let typed = args["wavBytes"] as? FlutterStandardTypedData else {
          result(false)
          return
        }
        let volume = Float((args["volume"] as? Double) ?? 0.55)
        self.play(data: typed.data, volume: volume)
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func configureSessionIfNeeded() {
    guard !sessionConfigured else { return }
    sessionConfigured = true
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.ambient, options: [.mixWithOthers])
      try session.setActive(true)
    } catch {
      // Non-fatal: silent mode or simulator audio quirk
    }
  }

  private func play(data: Data, volume: Float) {
    configureSessionIfNeeded()
    do {
      let player = try AVAudioPlayer(data: data)
      player.volume = max(0.0, min(1.0, volume))
      player.prepareToPlay()
      player.play()
      if players.count < poolSize {
        players.append(player)
      } else {
        players[nextIndex] = player
        nextIndex = (nextIndex + 1) % poolSize
      }
    } catch {
      // Ignore malformed audio buffer silently
    }
  }
}

final class TripLocationBridge: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var permissionResult: FlutterResult?
  private var locationResult: FlutterResult?
  private var timeoutWork: DispatchWorkItem?

  override init() {
    super.init()
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
  }

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.example.trip/location", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "checkPermission":
        result(self.statusString(self.currentAuthStatus()))
      case "requestPermission":
        let status = self.currentAuthStatus()
        if status == .notDetermined {
          self.permissionResult?(self.statusString(status))
          self.permissionResult = result
          self.manager.requestWhenInUseAuthorization()
        } else {
          result(self.statusString(status))
        }
      case "getCurrentPosition":
        let status = self.currentAuthStatus()
        guard status == .authorizedWhenInUse || status == .authorizedAlways else {
          result(nil)
          return
        }
        if let loc = self.manager.location, abs(loc.timestamp.timeIntervalSinceNow) < 15 {
          result(self.encode(loc))
          return
        }
        self.locationResult?(nil)
        self.timeoutWork?.cancel()
        self.locationResult = result
        let work = DispatchWorkItem { [weak self] in
          guard let self = self else { return }
          if let pending = self.locationResult {
            self.locationResult = nil
            pending(self.manager.location.map { self.encode($0) })
          }
        }
        self.timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0, execute: work)
        self.manager.requestLocation()
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func currentAuthStatus() -> CLAuthorizationStatus {
    if #available(iOS 14.0, *) {
      return manager.authorizationStatus
    }
    return CLLocationManager.authorizationStatus()
  }

  private func statusString(_ status: CLAuthorizationStatus) -> String {
    switch status {
    case .authorizedWhenInUse, .authorizedAlways:
      return "granted"
    case .denied:
      return "denied"
    case .restricted:
      return "restricted"
    case .notDetermined:
      return "notDetermined"
    @unknown default:
      return "denied"
    }
  }

  private func encode(_ location: CLLocation) -> [String: Any] {
    return [
      "latitude": location.coordinate.latitude,
      "longitude": location.coordinate.longitude,
      "accuracy": location.horizontalAccuracy,
      "timestampMs": Int(location.timestamp.timeIntervalSince1970 * 1000),
    ]
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    if let pending = permissionResult {
      let status = currentAuthStatus()
      if status != .notDetermined {
        permissionResult = nil
        pending(statusString(status))
      }
    }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    timeoutWork?.cancel()
    timeoutWork = nil
    guard let pending = locationResult else { return }
    locationResult = nil
    pending(locations.last.map { encode($0) })
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    timeoutWork?.cancel()
    timeoutWork = nil
    guard let pending = locationResult else { return }
    locationResult = nil
    pending(manager.location.map { encode($0) })
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let locationBridge = TripLocationBridge()
  private let sfxBridge = TripSfxBridge()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TripLocationBridge") {
      locationBridge.register(with: registrar.messenger())
    }
    if let sfxRegistrar = engineBridge.pluginRegistry.registrar(forPlugin: "TripSfxBridge") {
      sfxBridge.register(with: sfxRegistrar.messenger())
    }
  }
}
