import Foundation

/// What AirPlay, Bluetooth and this app call a board (`GET /system/name`).
/// Android has the same model.
struct BoardName: Decodable, Equatable {
    var name: String
    /// Its name when the owner chose none.
    var defaultName: String

    /// What the rename field starts with: empty on the default name, which an
    /// empty field stands for.
    var chosen: String { name == defaultName ? "" : name }
}
