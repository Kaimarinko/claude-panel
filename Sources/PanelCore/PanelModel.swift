import Combine
import Foundation

@MainActor
public final class PanelModel: ObservableObject {
    public enum State: Equatable {
        case ready([PanelButton])
        case error(String)
    }

    @Published public private(set) var state: State {
        didSet { if oldValue != state { stateDidChange.send(state) } }
    }
    /// Fires after the new value is stored (unlike `$state`, which fires in willSet).
    /// Use it when a subscriber must act synchronously while `state` is already current.
    public let stateDidChange = PassthroughSubject<State, Never>()
    public private(set) var lastSaveError: String?
    private let store: ButtonStore
    /// Raw bytes on disk when we last loaded or saved (nil = no file).
    private var snapshot: Data?

    public init(store: ButtonStore) {
        self.store = store
        state = .ready([])
        reloadFromDisk()
    }

    private func reloadFromDisk() {
        do {
            snapshot = try store.readFile()
            guard let data = snapshot else {
                state = .ready([])
                return
            }
            switch ButtonStore.parse(data) {
            case .loaded(let buttons): state = .ready(buttons)
            case .missing: state = .ready([])
            case .corrupt(let message): state = .error(message)
            }
        } catch {
            snapshot = nil
            state = .error("Couldn't read the file: \(error.localizedDescription)")
        }
    }

    public var filePath: String { store.fileURL.path }

    public var buttons: [PanelButton] {
        if case .ready(let buttons) = state { return buttons }
        return []
    }

    @discardableResult
    public func add(_ button: PanelButton) -> Bool {
        if buttons.contains(where: { $0.id == button.id }) {
            lastSaveError = "A button with that id already exists."
            return false
        }
        return mutate { list in
            list.append(button)
            return true
        }
    }

    @discardableResult
    public func update(_ button: PanelButton) -> Bool {
        mutate { list in
            guard let index = list.firstIndex(where: { $0.id == button.id }) else { return false }
            list[index] = button
            return true
        }
    }

    @discardableResult
    public func duplicate(id: UUID) -> Bool {
        mutate { list in
            guard let index = list.firstIndex(where: { $0.id == id }) else { return false }
            var copy = list[index]
            copy.id = UUID()
            list.insert(copy, at: index + 1)
            return true
        }
    }

    @discardableResult
    public func delete(id: UUID) -> Bool {
        mutate { list in
            guard let index = list.firstIndex(where: { $0.id == id }) else { return false }
            list.remove(at: index)
            return true
        }
    }

    /// Moves the button so it ends up at `toIndex` in the resulting list.
    @discardableResult
    public func move(id: UUID, toIndex: Int) -> Bool {
        mutate { list in
            guard let from = list.firstIndex(where: { $0.id == id }) else { return false }
            let item = list.remove(at: from)
            list.insert(item, at: min(max(toIndex, 0), list.count))
            return true
        }
    }

    private func mutate(_ change: (inout [PanelButton]) -> Bool) -> Bool {
        guard case .ready(var list) = state else {
            lastSaveError = "buttons.json couldn't be read, so changes are turned off until it's fixed."
            return false
        }
        guard change(&list) else {
            lastSaveError = "That button no longer exists."
            return false
        }
        if list == buttons {
            lastSaveError = nil
            return true
        }
        do {
            snapshot = try store.save(list, expectedSnapshot: snapshot)
            state = .ready(list)
            lastSaveError = nil
            return true
        } catch ButtonStoreError.changedOnDisk {
            reloadFromDisk()
            if case .ready = state {
                lastSaveError = "buttons.json changed outside the panel, so it was reloaded. Try again."
            } else {
                lastSaveError = "buttons.json changed outside the panel and can't be read."
            }
            return false
        } catch {
            lastSaveError = "Couldn't save buttons.json: \(error.localizedDescription)"
            return false
        }
    }
}
