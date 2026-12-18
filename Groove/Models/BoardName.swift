import Foundation

/// What can be named on a board: the Oceano itself, or one of its receivers.
/// Android has the same model.
enum NameTarget: Hashable {
    case board
    case receiver(StreamingExtraName)

    /// The receiver's name for messages; nil for the Oceano, which they are about already.
    var receiverTitle: String? {
        if case let .receiver(receiver) = self { receiver.title } else { nil }
    }
}

/// What a board and its receivers are called (`GET /system/name`).
/// Android has the same model.
struct BoardName: Decodable, Equatable {
    var name: String
    /// Its name when the owner chose none.
    var defaultName: String
    var receivers: Receivers

    struct Receivers: Decodable, Equatable {
        var airplay: ReceiverName
        var bluetooth: ReceiverName
    }

    struct ReceiverName: Decodable, Equatable {
        var name: String
        /// False while it follows the board's name.
        var own: Bool
    }

    func receiver(_ receiver: StreamingExtraName) -> ReceiverName {
        switch receiver {
        case .airplay: receivers.airplay
        case .bluetooth: receivers.bluetooth
        }
    }

    /// What the name field starts with: empty on the name an empty field stands for.
    func chosen(_ target: NameTarget) -> String {
        switch target {
        case .board: name == defaultName ? "" : name
        case let .receiver(receiver): self.receiver(receiver).own ? self.receiver(receiver).name : ""
        }
    }

    /// The name an empty field stands for.
    func fallback(_ target: NameTarget) -> String {
        switch target {
        case .board: defaultName
        case .receiver: name
        }
    }
}
