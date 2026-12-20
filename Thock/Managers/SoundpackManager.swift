import Foundation

final class SoundpackManager {
    static let shared = SoundpackManager()
    
    private var currentKeyboardSoundpack: Soundpack?
    private var currentMouseSoundpack: Soundpack?
    
    private init() {
        let db = SoundpackDatabase()
        
        if let id = UserDefaults.standard.currentKeyboardSoundpackId {
            currentKeyboardSoundpack = db.getSoundpack(by: id) ?? Self.fallback(for: "keyboard", in: db)
        } else {
            currentKeyboardSoundpack = Self.fallback(for: "keyboard", in: db)
        }
        UserDefaults.standard.currentKeyboardSoundpackId = currentKeyboardSoundpack?.id
        
        if let id = UserDefaults.standard.currentMouseSoundpackId {
            currentMouseSoundpack = db.getSoundpack(by: id) ?? Self.fallback(for: "mouse", in: db)
        } else {
            currentMouseSoundpack = Self.fallback(for: "mouse", in: db)
        }
        UserDefaults.standard.currentMouseSoundpackId = currentMouseSoundpack?.id
    }
    
    func setCurrentKeyboardSoundpack(_ soundpack: Soundpack) {
        currentKeyboardSoundpack = soundpack
        UserDefaults.standard.currentKeyboardSoundpackId = soundpack.id
    }
    
    func setCurrentMouseSoundpack(_ soundpack: Soundpack) {
        currentMouseSoundpack = soundpack
        UserDefaults.standard.currentMouseSoundpackId = soundpack.id
    }
    
    func getCurrentKeyboardSoundpack() -> Soundpack? {
        return currentKeyboardSoundpack
    }
    
    func getCurrentMouseSoundpack() -> Soundpack? {
        return currentMouseSoundpack
    }
    
    /// The pack to use when none is selected or the selected one is gone: the first one the
    /// menu shows, skipping packs the user hid
    private static func fallback(for category: String, in db: SoundpackDatabase) -> Soundpack? {
        let states = SoundpackUserStateStore.shared
        return SoundpackCycle.fallback(in: db.getSoundpacks(for: category),
                                       hidden: states.hiddenIds, displayNames: states.displayNames,
                                       sources: db.sourceKinds())
    }
    
    /// Re-validates both current soundpacks and falls back to first available of each category.
    func reloadCurrentSoundpacks() {
        let db = SoundpackDatabase()
        
        if let ksp = currentKeyboardSoundpack, db.getSoundpack(by: ksp.id) == nil {
            currentKeyboardSoundpack = Self.fallback(for: "keyboard", in: db)
            UserDefaults.standard.currentKeyboardSoundpackId = currentKeyboardSoundpack?.id
        }
        
        if let msp = currentMouseSoundpack, db.getSoundpack(by: msp.id) == nil {
            currentMouseSoundpack = Self.fallback(for: "mouse", in: db)
            UserDefaults.standard.currentMouseSoundpackId = currentMouseSoundpack?.id
        }
    }
}

private extension UserDefaults {
    var currentKeyboardSoundpackId: UUID? {
        get { (string(forKey: "currentKeyboardSoundpack")).flatMap { UUID(uuidString: $0) } }
        set { set(newValue?.uuidString, forKey: "currentKeyboardSoundpack") }
    }
    
    var currentMouseSoundpackId: UUID? {
        get { (string(forKey: "currentMouseSoundpack")).flatMap { UUID(uuidString: $0) } }
        set { set(newValue?.uuidString, forKey: "currentMouseSoundpack") }
    }
}
