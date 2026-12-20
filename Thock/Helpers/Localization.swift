import Foundation

// MARK: - Language Enum

enum AppLanguage: String, CaseIterable {
    case english = "en"
    case spanish = "es"
    case french = "fr"
    case chinese = "zh"
    case japanese = "ja"
    case german = "de"
    case vietnamese = "vi"
    case italian = "it"
    case portuguese = "pt"
    case russian = "ru"
    case polish = "pl"
    
    var displayName: String {
        switch self {
        case .english: return "English"
        case .spanish: return "Español"
        case .french: return "Français"
        case .chinese: return "中文"
        case .japanese: return "日本語"
        case .german: return "Deutsch"
        case .vietnamese: return "Tiếng Việt"
        case .italian: return "Italiano"
        case .portuguese: return "Português"
        case .russian: return "Русский"
        case .polish: return "Polski"
        }
    }
    
    static func fromSystem() -> AppLanguage {
        fromPreferredLanguages(Locale.preferredLanguages)
    }

    /// Picks the app language for the first of the user's preferred languages,
    /// matching on its language code ("pl-PL" -> Polish, "zh-Hans-CN" -> Chinese).
    static func fromPreferredLanguages(_ preferredLanguages: [String]) -> AppLanguage {
        guard let preferred = preferredLanguages.first else { return .english }
        let languageCode = String(preferred.prefix(2)).lowercased()
        return AppLanguage(rawValue: languageCode) ?? .english
    }
}

// MARK: - Localization Manager

final class LocalizationManager: ObservableObject {
    static let shared = LocalizationManager()
    
    private let key = "appLanguage"
    private var isInitialized = false
    
    @Published var current: AppLanguage {
        didSet {
            UserDefaults.standard.set(current.rawValue, forKey: key)
            if isInitialized {
                NotificationCenter.default.post(name: .languageDidChange, object: nil)
            }
        }
    }
    
    private init() {
        if let saved = UserDefaults.standard.string(forKey: key),
           let lang = AppLanguage(rawValue: saved) {
            self.current = lang
        } else {
            self.current = AppLanguage.fromSystem()
        }
        isInitialized = true
    }
}

extension Notification.Name {
    static let languageDidChange = Notification.Name("languageDidChange")
}

// MARK: - Localized Strings

struct L10n {
    private static var lang: AppLanguage { LocalizationManager.shared.current }
    
    // MARK: - Settings Tabs
    static var general: String {
        switch lang {
        case .english: return "General"
        case .spanish: return "General"
        case .french: return "Général"
        case .chinese: return "通用"
        case .japanese: return "一般"
        case .german: return "Allgemein"
        case .vietnamese: return "Cài đặt chung"
        case .italian: return "Generali"
        case .portuguese: return "Geral"
        case .russian: return "Основные"
        case .polish: return "Ogólne"
        }
    }
    
    static var sound: String {
        switch lang {
        case .english: return "Sound"
        case .spanish: return "Sonido"
        case .french: return "Son"
        case .chinese: return "声音"
        case .japanese: return "サウンド"
        case .german: return "Ton"
        case .vietnamese: return "Âm thanh"
        case .italian: return "Suono"
        case .portuguese: return "Som"
        case .russian: return "Звук"
        case .polish: return "Dźwięk"
        }
    }
    
    static var shortcuts: String {
        switch lang {
        case .english: return "Shortcuts"
        case .spanish: return "Atajos"
        case .french: return "Raccourcis"
        case .chinese: return "快捷键"
        case .japanese: return "ショートカット"
        case .german: return "Tastenkombinationen"
        case .vietnamese: return "Phím tắt"
        case .italian: return "Scorciatoie"
        case .portuguese: return "Atalhos"
        case .russian: return "Сочетания клавиш"
        case .polish: return "Skróty klawiszowe"
        }
    }
    
    // MARK: - System Section
    static var system: String {
        switch lang {
        case .english: return "System"
        case .spanish: return "Sistema"
        case .french: return "Système"
        case .chinese: return "系统"
        case .japanese: return "システム"
        case .german: return "System"
        case .vietnamese: return "Hệ thống"
        case .italian: return "Sistema"
        case .portuguese: return "Sistema"
        case .russian: return "Система"
        case .polish: return "System"
        }
    }
    
    static var launchAtLogin: String {
        switch lang {
        case .english: return "Launch Thock at login"
        case .spanish: return "Iniciar Thock al iniciar sesión"
        case .french: return "Lancer Thock au démarrage"
        case .chinese: return "登录时启动 Thock"
        case .japanese: return "ログイン時にThockを起動"
        case .german: return "Thock bei der Anmeldung öffnen"
        case .vietnamese: return "Khởi động Thock khi đăng nhập"
        case .italian: return "Apri Thock al login"
        case .portuguese: return "Abrir o Thock ao fazer login"
        case .russian: return "Запускать Thock при входе"
        case .polish: return "Uruchom Thock podczas logowania"
        }
    }
    
    static var launchAtLoginSubtitle: String {
        switch lang {
        case .english: return "Automatically start Thock when you log in"
        case .spanish: return "Iniciar Thock automáticamente al iniciar sesión"
        case .french: return "Démarrer automatiquement Thock à l'ouverture de session"
        case .chinese: return "登录时自动启动 Thock"
        case .japanese: return "ログイン時にThockを自動的に起動"
        case .german: return "Thock wird beim Anmelden automatisch geöffnet"
        case .vietnamese: return "Tự động khởi động Thock khi đăng nhập"
        case .italian: return "Apri automaticamente Thock all'avvio"
        case .portuguese: return "Abre o Thock automaticamente quando você faz login"
        case .russian: return "Автоматически запускать Thock при входе в систему"
        case .polish: return "Automatycznie uruchom Thock kiedy się zalogujesz"
        }
    }
    
    static var language: String {
        switch lang {
        case .english: return "Language"
        case .spanish: return "Idioma"
        case .french: return "Langue"
        case .chinese: return "语言"
        case .japanese: return "言語"
        case .german: return "Sprache"
        case .vietnamese: return "Ngôn ngữ"
        case .italian: return "Lingua"
        case .portuguese: return "Idioma"
        case .russian: return "Язык"
        case .polish: return "Język"
        }
    }
    
    static var languageSubtitle: String {
        switch lang {
        case .english: return "Choose your preferred language"
        case .spanish: return "Elige tu idioma preferido"
        case .french: return "Choisissez votre langue préférée"
        case .chinese: return "选择您的首选语言"
        case .japanese: return "言語を選択"
        case .german: return "Wählen Sie Ihre bevorzugte Sprache"
        case .vietnamese: return "Chọn ngôn ngữ bạn muốn sử dụng"
        case .italian: return "Scegli la tua lingua preferita"
        case .portuguese: return "Escolha o seu idioma preferido"
        case .russian: return "Выберите предпочитаемый язык"
        case .polish: return "Wybierz swój preferowany język"
        }
    }
    
    // MARK: - Menu Bar Icon
    static var hideMenuBarIcon: String {
        switch lang {
        case .english: return "Hide menu bar icon"
        case .spanish: return "Ocultar el icono de la barra de menús"
        case .french: return "Masquer l’icône de la barre des menus"
        case .chinese: return "隐藏菜单栏图标"
        case .japanese: return "メニューバーアイコンを非表示"
        case .german: return "Menüleistensymbol ausblenden"
        case .vietnamese: return "Ẩn biểu tượng trên thanh menu"
        case .italian: return "Nascondi l’icona nella barra dei menu"
        case .portuguese: return "Ocultar o ícone da barra de menus"
        case .russian: return "Скрыть значок в строке меню"
        case .polish: return "Ukryj ikonę na pasku menu"
        }
    }
    
    static var hideMenuBarIconSubtitle: String {
        switch lang {
        case .english: return "Open Thock again to show settings"
        case .spanish: return "Abre Thock de nuevo para ver los ajustes"
        case .french: return "Ouvrez Thock à nouveau pour afficher les réglages"
        case .chinese: return "再次打开 Thock 即可显示设置"
        case .japanese: return "Thock をもう一度開くと設定が表示されます"
        case .german: return "Öffnen Sie Thock erneut, um die Einstellungen anzuzeigen"
        case .vietnamese: return "Mở lại Thock để hiển thị cài đặt"
        case .italian: return "Riapri Thock per mostrare le impostazioni"
        case .portuguese: return "Abra o Thock novamente para mostrar as definições"
        case .russian: return "Откройте Thock снова, чтобы показать настройки"
        case .polish: return "Otwórz Thock ponownie, aby wyświetlić ustawienia"
        }
    }
    
    static var hideMenuBarIconAlertTitle: String {
        switch lang {
        case .english: return "Hide the menu bar icon?"
        case .spanish: return "¿Ocultar el icono de la barra de menús?"
        case .french: return "Masquer l’icône de la barre des menus ?"
        case .chinese: return "隐藏菜单栏图标？"
        case .japanese: return "メニューバーアイコンを非表示にしますか？"
        case .german: return "Menüleistensymbol ausblenden?"
        case .vietnamese: return "Ẩn biểu tượng trên thanh menu?"
        case .italian: return "Nascondere l’icona nella barra dei menu?"
        case .portuguese: return "Ocultar o ícone da barra de menus?"
        case .russian: return "Скрыть значок в строке меню?"
        case .polish: return "Ukryć ikonę na pasku menu?"
        }
    }
    
    static var hideMenuBarIconAlertMessage: String {
        switch lang {
        case .english: return "Thock keeps running and playing sounds. To get back to settings, open Thock again from Finder, Spotlight or Launchpad, or run “thock-cli show-settings” in Terminal. You can show the icon again from there."
        case .spanish: return "Thock sigue funcionando y reproduciendo sonidos. Para volver a los ajustes, abre Thock de nuevo desde Finder, Spotlight o Launchpad, o ejecuta “thock-cli show-settings” en Terminal. Desde ahí puedes volver a mostrar el icono."
        case .french: return "Thock continue de fonctionner et de jouer des sons. Pour revenir aux réglages, ouvrez à nouveau Thock depuis le Finder, Spotlight ou Launchpad, ou exécutez « thock-cli show-settings » dans Terminal. Vous pourrez y réafficher l’icône."
        case .chinese: return "Thock 会继续运行并播放声音。要返回设置，请从访达、聚焦或启动台再次打开 Thock，或在终端中运行“thock-cli show-settings”。你可以在那里重新显示图标。"
        case .japanese: return "Thock は引き続き動作し、サウンドを再生します。設定に戻るには、Finder、Spotlight、または Launchpad から Thock をもう一度開くか、ターミナルで「thock-cli show-settings」を実行してください。そこでアイコンを再表示できます。"
        case .german: return "Thock läuft weiter und spielt Töne ab. Um zu den Einstellungen zurückzukehren, öffnen Sie Thock erneut über den Finder, Spotlight oder das Launchpad oder führen Sie „thock-cli show-settings“ im Terminal aus. Dort können Sie das Symbol wieder einblenden."
        case .vietnamese: return "Thock vẫn tiếp tục chạy và phát âm thanh. Để quay lại cài đặt, hãy mở lại Thock từ Finder, Spotlight hoặc Launchpad, hoặc chạy “thock-cli show-settings” trong Terminal. Bạn có thể hiện lại biểu tượng tại đó."
        case .italian: return "Thock continua a funzionare e a riprodurre i suoni. Per tornare alle impostazioni, riapri Thock dal Finder, da Spotlight o dal Launchpad, oppure esegui “thock-cli show-settings” nel Terminale. Da lì puoi mostrare di nuovo l’icona."
        case .portuguese: return "O Thock continua a funcionar e a reproduzir sons. Para voltar às definições, abra o Thock novamente a partir do Finder, do Spotlight ou do Launchpad, ou execute “thock-cli show-settings” no Terminal. Aí pode voltar a mostrar o ícone."
        case .russian: return "Thock продолжит работать и воспроизводить звуки. Чтобы вернуться к настройкам, снова откройте Thock из Finder, Spotlight или Launchpad либо выполните «thock-cli show-settings» в Терминале. Там же можно снова показать значок."
        case .polish: return "Thock nadal działa i odtwarza dźwięki. Aby wrócić do ustawień, otwórz Thock ponownie z Findera, Spotlight lub Launchpada albo uruchom „thock-cli show-settings” w Terminalu. Stamtąd możesz ponownie pokazać ikonę."
        }
    }
    
    static var hideMenuBarIconConfirm: String {
        switch lang {
        case .english: return "Hide Icon"
        case .spanish: return "Ocultar icono"
        case .french: return "Masquer l’icône"
        case .chinese: return "隐藏图标"
        case .japanese: return "非表示にする"
        case .german: return "Symbol ausblenden"
        case .vietnamese: return "Ẩn biểu tượng"
        case .italian: return "Nascondi icona"
        case .portuguese: return "Ocultar ícone"
        case .russian: return "Скрыть значок"
        case .polish: return "Ukryj ikonę"
        }
    }
    
    static var cancel: String {
        switch lang {
        case .english: return "Cancel"
        case .spanish: return "Cancelar"
        case .french: return "Annuler"
        case .chinese: return "取消"
        case .japanese: return "キャンセル"
        case .german: return "Abbrechen"
        case .vietnamese: return "Hủy"
        case .italian: return "Annulla"
        case .portuguese: return "Cancelar"
        case .russian: return "Отмена"
        case .polish: return "Anuluj"
        }
    }
    
    // MARK: - More Section
    static var more: String {
        switch lang {
        case .english: return "More"
        case .spanish: return "Más"
        case .french: return "Plus"
        case .chinese: return "更多"
        case .japanese: return "その他"
        case .german: return "Mehr"
        case .vietnamese: return "Khác"
        case .italian: return "Altro"
        case .portuguese: return "Mais"
        case .russian: return "Дополнительно"
        case .polish: return "Więcej"
        }
    }
    
    static var aboutThisVersion: String {
        switch lang {
        case .english: return "About this version"
        case .spanish: return "Acerca de esta versión"
        case .french: return "À propos de cette version"
        case .chinese: return "关于此版本"
        case .japanese: return "このバージョンについて"
        case .german: return "Über diese Version"
        case .vietnamese: return "Giới thiệu phiên bản"
        case .italian: return "Riguardo questa versione"
        case .portuguese: return "Sobre esta versão"
        case .russian: return "Об этой версии"
        case .polish: return "Informacje o wersji"
        }
    }
    
    static var contribute: String {
        switch lang {
        case .english: return "Contribute"
        case .spanish: return "Contribuir"
        case .french: return "Contribuer"
        case .chinese: return "贡献代码"
        case .japanese: return "貢献する"
        case .german: return "Mitwirken"
        case .vietnamese: return "Đóng góp"
        case .italian: return "Contribuisci"
        case .portuguese: return "Contribuir"
        case .russian: return "Внести вклад"
        case .polish: return "Kontrybuuj"
        }
    }
    
    static var reportBug: String {
        switch lang {
        case .english: return "Report a bug"
        case .spanish: return "Informar un error"
        case .french: return "Signaler un bug"
        case .chinese: return "报告问题"
        case .japanese: return "バグを報告"
        case .german: return "Einen Fehler melden"
        case .vietnamese: return "Báo cáo lỗi"
        case .italian: return "Segnala un bug"
        case .portuguese: return "Relatar um erro"
        case .russian: return "Сообщить об ошибке"
        case .polish: return "Zgłoś wystąpienie błędu"
        }
    }
    
    // MARK: - Sound Settings
    static var output: String {
        switch lang {
        case .english: return "Output"
        case .spanish: return "Salida"
        case .french: return "Sortie"
        case .chinese: return "输出"
        case .japanese: return "出力"
        case .german: return "Ausgabe"
        case .vietnamese: return "Đầu ra"
        case .italian: return "Uscita"
        case .portuguese: return "Saída"
        case .russian: return "Вывод"
        case .polish: return "Wyjście"
        }
    }
    
    static var volume: String {
        switch lang {
        case .english: return "Volume"
        case .spanish: return "Volumen"
        case .french: return "Volume"
        case .chinese: return "音量"
        case .japanese: return "音量"
        case .german: return "Lautstärke"
        case .vietnamese: return "Âm lượng"
        case .italian: return "Volume"
        case .portuguese: return "Volume"
        case .russian: return "Громкость"
        case .polish: return "Głośność"
        }
    }
    
    static var master: String {
        switch lang.rawValue {
        case "es": return "General"
        case "fr": return "Principal"
        case "zh": return "主音量"
        case "ja": return "マスター"
        case "de": return "Gesamt"
        case "vi": return "Tổng"
        case "it": return "Generale"
        case "pt": return "Geral"
        case "ru": return "Общая"
        case "pl": return "Główna"
        default: return "Master"
        }
    }

    static var playThrough: String {
        switch lang {
        case .english: return "Play sound effects through"
        case .spanish: return "Reproducir efectos de sonido a través de"
        case .french: return "Lire les effets sonores via"
        case .chinese: return "播放声音效果通过"
        case .japanese: return "サウンドの出力先"
        case .german: return "Ton wiedergeben über"
        case .vietnamese: return "Phát âm thanh qua"
        case .italian: return "Riproduci effetti audio tramite"
        case .portuguese: return "Reproduzir efeitos sonoros em"
        case .russian: return "Воспроизводить звуковые эффекты через"
        case .polish: return "Odtwarzaj efekty dźwiękowe przez"
        }
    }
    
    static var systemDefault: String {
        switch lang {
        case .english: return "System Default"
        case .spanish: return "Predeterminado del sistema"
        case .french: return "Par défaut du système"
        case .chinese: return "系统默认"
        case .japanese: return "システムデフォルト"
        case .german: return "Standard-Ausgabegerät"
        case .vietnamese: return "Mặc định hệ thống"
        case .italian: return "Predefinito di sistema"
        case .portuguese: return "Padrão do sistema"
        case .russian: return "По умолчанию"
        case .polish: return "Wybór systemowy"
        }
    }
    
    static var filters: String {
        switch lang {
        case .english: return "Filters"
        case .spanish: return "Filtros"
        case .french: return "Filtres"
        case .chinese: return "过滤器"
        case .japanese: return "フィルター"
        case .german: return "Filter"
        case .vietnamese: return "Bộ lọc"
        case .italian: return "Filtri"
        case .portuguese: return "Filtros"
        case .russian: return "Фильтры"
        case .polish: return "Filtry"
        }
    }
    
    static var disableModifierKeys: String {
        switch lang {
        case .english: return "Disable sound for modifier keys"
        case .spanish: return "Desactivar el sonido para las teclas modificadoras"
        case .french: return "Désactiver le son pour les touches de modification"
        case .chinese: return "禁用修饰键声音"
        case .japanese: return "修飾キーのサウンドを無効化"
        case .german: return "Ton für Modifikator-Tasten deaktivieren"
        case .vietnamese: return "Tắt âm cho phím chức năng"
        case .italian: return "Disattiva i suoni per i tasti modificatori"
        case .portuguese: return "Desativar som das teclas modificadoras"
        case .russian: return "Отключать звук для клавиш-модификаторов"
        case .polish: return "Wyłącz dźwięk klawiszy modyfikujących"
        }
    }
    
    static var disableModifierKeysSubtitle: String {
        switch lang {
        case .english: return "Mute sounds when pressing modifier keys (Cmd, Shift, etc.)"
        case .spanish: return "Silenciar sonidos al pulsar las teclas modificadoras (Cmd, Shift, etc.)"
        case .french: return "Désactiver les sons lors de l'appui sur les touches de modification (Cmd, Shift, etc.)"
        case .chinese: return "按下修饰键时静音（Cmd、Shift 等）"
        case .japanese: return "修飾キー（Cmd、Shiftなど）を押したときにミュート"
        case .german: return "Töne deaktivieren, wenn Modifikator-Tasten (Cmd, Shift, usw.) gedrückt sind"
        case .vietnamese: return "Tắt âm thanh khi nhấn các phím chức năng (Cmd, Shift, v.v.)"
        case .italian: return "Silenzia i suoni quando si premono i tasti modificatori (Cmd, Shift, ecc.)"
        case .portuguese: return "Silencia os sons ao pressionar teclas modificadoras (Cmd, Shift etc.)"
        case .russian: return "Отключать звуки при нажатии клавиш-модификаторов (Cmd, Shift и т. д.)"
        case .polish: return "Wycisz dźwięki podczas wciskania klawiszy modyfikujących (Cmd, Shift itp.)"
        }
    }
    
    static var ignoreRapidKeys: String {
        switch lang {
        case .english: return "Ignore rapid key events"
        case .spanish: return "Ignorar eventos rápidos de teclas"
        case .french: return "Ignorer les frappes rapides"
        case .chinese: return "忽略快速连续按键"
        case .japanese: return "高速キー入力を無視"
        case .german: return "Schnelle Tastenfolgen ignorieren"
        case .vietnamese: return "Bỏ qua các phím bấm quá nhanh"
        case .italian: return "Ignora pressioni rapide dei tasti"
        case .portuguese: return "Ignorar eventos rápidos de teclas"
        case .russian: return "Игнорировать быстрые нажатия клавиш"
        case .polish: return "Ignoruj szybkie wciśnięcia klawiszy"
        }
    }
    
    static var ignoreRapidKeysSubtitle: String {
        switch lang {
        case .english: return "Filter out key events that occur too quickly in succession"
        case .spanish: return "Filtrar los eventos de teclas que ocurren en sucesión demasiado rápida"
        case .french: return "Filtrer les événements de touches qui se produisent trop rapidement"
        case .chinese: return "过滤掉过快的连续按键事件"
        case .japanese: return "連続して発生する高速なキーイベントをフィルタリング"
        case .german: return "Schnell aufeinanderfolgende Tasteneingaben ignorieren"
        case .vietnamese: return "Lọc bỏ các sự kiện phím xảy ra quá nhanh"
        case .italian: return "Filtra i tasti premuti in successione troppo velocemente"
        case .portuguese: return "Ignora eventos de teclas que ocorrem em sequência rápida demais"
        case .russian: return "Игнорировать нажатия клавиш, следующие слишком быстро друг за другом"
        case .polish: return "Pomiń wciśnięcia klawiszy następujące zbyt szybko po sobie"
        }
    }
    
    static var autoMuteOnMicrophoneUse: String {
        switch lang {
        case .english: return "Auto-mute when microphone is in use"
        case .spanish: return "Silencio automático al usar el micrófono"
        case .french: return "Mise en sourdine automatique pendant l'utilisation du microphone"
        case .chinese: return "麦克风使用时自动静音"
        case .japanese: return "マイク使用時に自動ミュート"
        case .german: return "Automatisch stummschalten bei Mikrofonnutzung"
        case .vietnamese: return "Tự động tắt tiếng khi micrô đang được sử dụng"
        case .italian: return "Silenzia automaticamente durante l'uso del microfono"
        case .portuguese: return "Silenciar automaticamente com o microfone em uso"
        case .russian: return "Отключать звук при использовании микрофона"
        case .polish: return "Automatycznie wycisz, gdy mikrofon jest używany"
        }
    }

    static var autoMuteOnMicrophoneUseSubtitle: String {
        switch lang {
        case .english: return "Automatically mute sounds when an app is using the microphone"
        case .spanish: return "Silencia automáticamente cuando una app está usando el micrófono"
        case .french: return "Désactiver automatiquement les sons lorsqu'une app utilise le microphone"
        case .chinese: return "当应用正在使用麦克风时自动静音"
        case .japanese: return "アプリがマイクを使用中は自動的にミュート"
        case .german: return "Automatisch stummschalten, wenn eine App das Mikrofon verwendet"
        case .vietnamese: return "Tự động tắt tiếng khi một ứng dụng đang sử dụng micrô"
        case .italian: return "Silenzia automaticamente i suoni quando un'app sta usando il microfono"
        case .portuguese: return "Silenciar automaticamente quando um app estiver usando o microfone"
        case .russian: return "Автоматически отключать звук, когда приложение использует микрофон"
        case .polish: return "Automatycznie wycisz dźwięki, gdy jakaś aplikacja korzysta z mikrofonu"
        }
    }

    static var autoMute: String {
        switch lang {
        case .english: return "Auto-mute with music apps"
        case .spanish: return "Silencio automático con apps de música"
        case .french: return "Mise en sourdine automatique avec les apps de musique"
        case .chinese: return "音乐应用播放时自动静音"
        case .japanese: return "音楽アプリ再生時に自動ミュート"
        case .german: return "Automatisch stummschalten bei Musik-Apps"
        case .vietnamese: return "Tự động tắt tiếng khi có ứng dụng nhạc"
        case .italian: return "Silenzia automaticamente con app di musica"
        case .portuguese: return "Silenciar automaticamente com apps de música"
        case .russian: return "Отключать звук при воспроизведении музыки"
        case .polish: return "Automatycznie wycisz podczas słuchania muzyki"
        }
    }
    
    static var autoMuteSubtitle: String {
        switch lang {
        case .english: return "Automatically mute sounds when Music, Spotify, or VLC is playing"
        case .spanish: return "Silencia automáticamente cuando Music, Spotify o VLC están reproduciendo"
        case .french: return "Désactiver automatiquement les sons lors de la lecture dans Music, Spotify ou VLC"
        case .chinese: return "当 Music、Spotify 或 VLC 播放时自动静音"
        case .japanese: return "Music、Spotify、VLC の再生中は自動的にミュート"
        case .german: return "Automatisch stummschalten bei Wiedergabe in Music, Spotify oder VLC"
        case .vietnamese: return "Tự động tắt tiếng khi Music, Spotify hoặc VLC đang phát"
        case .italian: return "Silenzia automaticamente i suoni quando Musica, Spotify o VLC sono in riproduzione"
        case .portuguese: return "Silenciar automaticamente quando Music, Spotify ou VLC estiverem reproduzindo"
        case .russian: return "Автоматически отключать звук при воспроизведении в Music, Spotify или VLC"
        case .polish: return "Automatycznie wycisz dźwięki podczas odtwarzania Muzyki, Spotify lub VLC"
        }
    }
    
    static var soundpacks: String {
        switch lang {
        case .english: return "Soundpacks"
        case .spanish: return "Paquetes de sonido"
        case .french: return "Packs de sons"
        case .chinese: return "音效包"
        case .japanese: return "サウンドパック"
        case .german: return "Soundeffektpakete"
        case .vietnamese: return "Gói âm thanh"
        case .italian: return "Pacchetti audio"
        case .portuguese: return "Pacotes de som"
        case .russian: return "Звуковые наборы"
        case .polish: return "Pakiety dźwięków"
        }
    }
    
    static var refreshKeyboardSoundpacks: String {
        switch lang {
        case .english: return "Refresh keyboard soundpacks"
        case .spanish: return "Actualizar paquetes de sonido del teclado"
        case .french: return "Actualiser les packs de sons du clavier"
        case .chinese: return "刷新键盘音效包"
        case .japanese: return "キーボードのサウンドパックを更新"
        case .german: return "Tastatur-Soundpakete aktualisieren"
        case .vietnamese: return "Làm mới gói âm thanh bàn phím"
        case .italian: return "Aggiorna i pacchetti audio della tastiera"
        case .portuguese: return "Atualizar pacotes de som do teclado"
        case .russian: return "Обновить звуковые пакеты клавиатуры"
        case .polish: return "Odśwież pakiety dźwięków klawiatury"
        }
    }

    static var refreshMouseSoundpacks: String {
        switch lang {
        case .english: return "Refresh mouse soundpacks"
        case .spanish: return "Actualizar paquetes de sonido del ratón"
        case .french: return "Actualiser les packs de sons de la souris"
        case .chinese: return "刷新鼠标音效包"
        case .japanese: return "マウスのサウンドパックを更新"
        case .german: return "Maus-Soundpakete aktualisieren"
        case .vietnamese: return "Làm mới gói âm thanh chuột"
        case .italian: return "Aggiorna i pacchetti audio del mouse"
        case .portuguese: return "Atualizar pacotes de som do mouse"
        case .russian: return "Обновить звуковые пакеты мыши"
        case .polish: return "Odśwież pakiety dźwięków myszy"
        }
    }

    static var retryLoadingKeyboardSoundpacks: String {
        switch lang {
        case .english: return "Retry loading keyboard soundpacks"
        case .spanish: return "Reintentar la carga de paquetes de sonido del teclado"
        case .french: return "Réessayer de charger les packs de sons du clavier"
        case .chinese: return "重新加载键盘音效包"
        case .japanese: return "キーボードのサウンドパックの読み込みを再試行"
        case .german: return "Tastatur-Soundpakete erneut laden"
        case .vietnamese: return "Thử tải lại gói âm thanh bàn phím"
        case .italian: return "Riprova a caricare i pacchetti audio della tastiera"
        case .portuguese: return "Tentar carregar os pacotes de som do teclado novamente"
        case .russian: return "Повторить загрузку звуковых пакетов клавиатуры"
        case .polish: return "Ponów wczytywanie pakietów dźwięków klawiatury"
        }
    }

    static var retryLoadingMouseSoundpacks: String {
        switch lang {
        case .english: return "Retry loading mouse soundpacks"
        case .spanish: return "Reintentar la carga de paquetes de sonido del ratón"
        case .french: return "Réessayer de charger les packs de sons de la souris"
        case .chinese: return "重新加载鼠标音效包"
        case .japanese: return "マウスのサウンドパックの読み込みを再試行"
        case .german: return "Maus-Soundpakete erneut laden"
        case .vietnamese: return "Thử tải lại gói âm thanh chuột"
        case .italian: return "Riprova a caricare i pacchetti audio del mouse"
        case .portuguese: return "Tentar carregar os pacotes de som do mouse novamente"
        case .russian: return "Повторить загрузку звуковых пакетов мыши"
        case .polish: return "Ponów wczytywanie pakietów dźwięków myszy"
        }
    }

    static func removeSoundpack(_ name: String) -> String {
        switch lang {
        case .english: return "Remove \(name)"
        case .spanish: return "Eliminar \(name)"
        case .french: return "Supprimer \(name)"
        case .chinese: return "移除\(name)"
        case .japanese: return "\(name)を削除"
        case .german: return "\(name) entfernen"
        case .vietnamese: return "Xóa \(name)"
        case .italian: return "Rimuovi \(name)"
        case .portuguese: return "Remover \(name)"
        case .russian: return "Удалить \(name)"
        case .polish: return "Usuń \(name)"
        }
    }

    static func soundpackRemoveFailed(_ name: String) -> String {
        switch lang {
        case .english: return "Couldn't remove \(name)."
        case .spanish: return "No se pudo eliminar \(name)."
        case .french: return "Impossible de supprimer \(name)."
        case .chinese: return "无法移除\(name)。"
        case .japanese: return "\(name)を削除できませんでした。"
        case .german: return "\(name) konnte nicht entfernt werden."
        case .vietnamese: return "Không thể xóa \(name)."
        case .italian: return "Impossibile rimuovere \(name)."
        case .portuguese: return "Não foi possível remover \(name)."
        case .russian: return "Не удалось удалить \(name)."
        case .polish: return "Nie udało się usunąć \(name)."
        }
    }

    static func soundpackImportFailed(_ name: String) -> String {
        switch lang {
        case .english: return "Couldn't import \(name)."
        case .spanish: return "No se pudo importar \(name)."
        case .french: return "Impossible d'importer \(name)."
        case .chinese: return "无法导入\(name)。"
        case .japanese: return "\(name)を読み込めませんでした。"
        case .german: return "\(name) konnte nicht importiert werden."
        case .vietnamese: return "Không thể nhập \(name)."
        case .italian: return "Impossibile importare \(name)."
        case .portuguese: return "Não foi possível importar \(name)."
        case .russian: return "Не удалось импортировать \(name)."
        case .polish: return "Nie udało się zaimportować \(name)."
        }
    }

    static func installSoundpack(_ name: String) -> String {
        switch lang {
        case .english: return "Install \(name)"
        case .spanish: return "Instalar \(name)"
        case .french: return "Installer \(name)"
        case .chinese: return "安装\(name)"
        case .japanese: return "\(name)をインストール"
        case .german: return "\(name) installieren"
        case .vietnamese: return "Cài đặt \(name)"
        case .italian: return "Installa \(name)"
        case .portuguese: return "Instalar \(name)"
        case .russian: return "Установить \(name)"
        case .polish: return "Zainstaluj \(name)"
        }
    }

    static var explore: String {
        switch lang {
        case .english: return "Explore"
        case .spanish: return "Explorar"
        case .french: return "Explorer"
        case .chinese: return "探索"
        case .japanese: return "探索"
        case .german: return "Erkunden"
        case .vietnamese: return "Khám phá"
        case .italian: return "Esplora"
        case .portuguese: return "Explorar"
        case .russian: return "Обзор"
        case .polish: return "Odkrywaj"
        }
    }
    
    static var soundpackDirectory: String {
        switch lang {
        case .english: return "Soundpack directory"
        case .spanish: return "Directorio de soundpack"
        case .french: return "Répertoire de packs de sons"
        case .chinese: return "音效包目录"
        case .japanese: return "サウンドパックディレクトリ"
        case .german: return "Soundpaket-Verzeichnis"
        case .vietnamese: return "Thư mục gói âm thanh"
        case .italian: return "Cartella pacchetti audio"
        case .portuguese: return "Pasta dos pacotes de som"
        case .russian: return "Каталог звуковых наборов"
        case .polish: return "Folder pakietów dźwiękowych"
        }
    }
    
    static var soundpackCreationGuide: String {
        switch lang {
        case .english: return "Soundpack creation guide"
        case .spanish: return "Guía para crear un paquete de sonido"
        case .french: return "Guide de création de pack de sons"
        case .chinese: return "音效包创建指南"
        case .japanese: return "サウンドパック作成ガイド"
        case .german: return "Anleitung zur Soundpaket-Erstellung"
        case .vietnamese: return "Hướng dẫn tạo gói âm thanh"
        case .italian: return "Guida alla creazione di pacchetti audio"
        case .portuguese: return "Guia de criação de pacotes de som"
        case .russian: return "Руководство по созданию звуковых наборов"
        case .polish: return "Instrukcja tworzenia pakietów dźwiękowych"
        }
    }
    
    static var open: String {
        switch lang {
        case .english: return "Open"
        case .spanish: return "Abrir"
        case .french: return "Ouvrir"
        case .chinese: return "打开"
        case .japanese: return "開く"
        case .german: return "Öffnen"
        case .vietnamese: return "Mở"
        case .italian: return "Apri"
        case .portuguese: return "Abrir"
        case .russian: return "Открыть"
        case .polish: return "Otwórz"
        }
    }
    
    static var performance: String {
        switch lang {
        case .english: return "Performance"
        case .spanish: return "Rendimiento"
        case .french: return "Performance"
        case .chinese: return "性能"
        case .japanese: return "パフォーマンス"
        case .german: return "Leistung"
        case .vietnamese: return "Hiệu năng"
        case .italian: return "Prestazioni"
        case .portuguese: return "Desempenho"
        case .russian: return "Производительность"
        case .polish: return "Wydajność"
        }
    }
    
    static var audioLatency: String {
        switch lang {
        case .english: return "Audio latency"
        case .spanish: return "Latencia de audio"
        case .french: return "Latence audio"
        case .chinese: return "音频延迟"
        case .japanese: return "オーディオ遅延"
        case .german: return "Audio-Latenz"
        case .vietnamese: return "Độ trễ âm thanh"
        case .italian: return "Latenza audio"
        case .portuguese: return "Latência de áudio"
        case .russian: return "Задержка звука"
        case .polish: return "Opóźnienie dźwięku"
        }
    }
    
    static var audioLatencySubtitle: String {
        switch lang {
        case .english: return "- Ultra Low: most responsive, highest CPU usage\n- Low: very responsive, high CPU usage\n- Normal: balanced performance (recommended)\n- High: lower CPU usage, slight delay\n- Very High: lowest CPU usage, noticeable delay"
        case .spanish: return "- Ultra Bajo: máxima reactividad, mayor uso de la CPU\n- Bajo: muy reactivo, alto uso de la CPU\n- Normal: rendimiento equilibrado (recomendado)\n- Alto: menor uso de la CPU, leve retardo\n- Muy Alto: mínimo uso de la CPU, retraso notable"
        case .french: return "- Ultra faible : Réactivité maximale, utilisation CPU élevée\n- Faible : Très réactif, utilisation CPU importante\n- Normale : Performance équilibrée (recommandé)\n- Élevée : Utilisation CPU réduite, légère latence\n- Très élevée : Utilisation CPU minimale, latence notable"
        case .chinese: return "- 超低：响应最快，CPU 占用最高\n- 低：响应很快，CPU 占用较高\n- 正常：性能均衡（推荐）\n- 高：CPU 占用较低，略有延迟\n- 非常高：CPU 占用最低，延迟明显"
        case .japanese: return "- 超低：最も応答性が高く、CPU使用率が最も高い\n- 低：非常に応答性が高く、CPU使用率が高い\n- 通常：バランスの取れたパフォーマンス（推奨）\n- 高：CPU使用率が低く、わずかな遅延\n- 非常に高い：CPU使用率が最も低く、顕著な遅延"
        case .german: return "- Ultra niedrig: am reaktionsschnellsten, höchste CPU-Auslastung\n- Niedrig: sehr reaktionsschnell, hohe CPU-Auslastung\n- Normal: Ausgewogene Leistung (empfohlen)\n- Hoch: niedrigere CPU-Auslastung, leichte Verzögerungen\n- Sehr Hoch: Niedrigste CPU-Auslastung, spürbare Verzögerungen"
        case .vietnamese: return "- Cực thấp: Phản hồi nhanh nhất, tốn nhiều CPU nhất\n- Thấp: Phản hồi nhanh, tốn nhiều CPU\n- Trung bình: Hiệu năng cân bằng (khuyên dùng)\n- Cao: Tốn ít CPU hơn, có độ trễ nhẹ\n- Rất cao: Tốn ít CPU nhất, độ trễ rõ rệt"
        case .italian: return "- Ultra Bassa: molto reattiva, altissimo utilizzo CPU\n- Bassa: molto reattiva, alto utilizzo CPU\n- Normale: prestazioni bilanciate (consigliato)\n- Alta: minor utilizzo CPU, leggero ritardo\n- Molto Alta: minimo utilizzo CPU, ritardo notevole"
        case .portuguese: return "- Ultra baixa: máxima resposta, maior uso de CPU\n- Baixa: bem responsiva, alto uso de CPU\n- Normal: desempenho equilibrado (recomendado)\n- Alta: menor uso de CPU, leve atraso\n- Muito alta: mínimo uso de CPU, atraso perceptível"
        case .russian: return "— Ультранизкая: максимальная отзывчивость, максимальная нагрузка на ЦП\n— Низкая: очень высокая отзывчивость, высокая нагрузка на ЦП\n— Обычная: сбалансированная производительность (рекомендуется)\n— Высокая: меньшая нагрузка на ЦП, небольшая задержка\n— Очень высокая: минимальная нагрузка на ЦП, заметная задержка"
        case .polish: return "- Minimalne: najwyższa responsywność, najwyższe użycie procesora\n- Niskie: bardzo responsywny, wysokie użycie procesora\n- Normalne: zrównoważona wydajność (zalecana)\n- Wysokie: niższe użycie procesora, niewielkie opóźnienie\n- Bardzo wysokie: najniższe użycie procesora, zauważalne opóźnienie"
        }
    }
    
    static var ultraLow: String {
        switch lang {
        case .english: return "Ultra Low"
        case .spanish: return "Ultra Bajo"
        case .french: return "Ultra faible"
        case .chinese: return "超低"
        case .japanese: return "超低"
        case .german: return "Ultra niedrig"
        case .vietnamese: return "Cực thấp"
        case .italian: return "Ultra Bassa"
        case .portuguese: return "Ultra baixa"
        case .russian: return "Ультранизкая"
        case .polish: return "Minimalne"
        }
    }
    
    static var low: String {
        switch lang {
        case .english: return "Low"
        case .spanish: return "Bajo"
        case .french: return "Faible"
        case .chinese: return "低"
        case .japanese: return "低"
        case .german: return "Niedrig"
        case .vietnamese: return "Thấp"
        case .italian: return "Bassa"
        case .portuguese: return "Baixa"
        case .russian: return "Низкая"
        case .polish: return "Niskie"
        }
    }
    
    static var normal: String {
        switch lang {
        case .english: return "Normal"
        case .spanish: return "Normal"
        case .french: return "Normale"
        case .chinese: return "正常"
        case .japanese: return "通常"
        case .german: return "Normal"
        case .vietnamese: return "Trung bình"
        case .italian: return "Normale"
        case .portuguese: return "Normal"
        case .russian: return "Обычная"
        case .polish: return "Normalne"
        }
    }
    
    static var high: String {
        switch lang {
        case .english: return "High"
        case .spanish: return "Alto"
        case .french: return "Élevée"
        case .chinese: return "高"
        case .japanese: return "高"
        case .german: return "Hoch"
        case .vietnamese: return "Cao"
        case .italian: return "Alta"
        case .portuguese: return "Alta"
        case .russian: return "Высокая"
        case .polish: return "Wysokie"
        }
    }
    
    static var veryHigh: String {
        switch lang {
        case .english: return "Very High"
        case .spanish: return "Muy Alto"
        case .french: return "Très élevée"
        case .chinese: return "非常高"
        case .japanese: return "非常に高い"
        case .german: return "Sehr Hoch"
        case .vietnamese: return "Rất cao"
        case .italian: return "Molto Alta"
        case .portuguese: return "Muito alta"
        case .russian: return "Очень высокая"
        case .polish: return "Bardzo wysokie"
        }
    }
    
    static var reduceCPU: String {
        switch lang {
        case .english: return "Reduce CPU usage when idle"
        case .spanish: return "Reducir el uso de la CPU en reposo"
        case .french: return "Réduire le CPU pendant l'inactivité"
        case .chinese: return "空闲时降低 CPU 占用"
        case .japanese: return "アイドル時にCPU使用率を削減"
        case .german: return "CPU-Auslastung während Untätigkeit reduzieren"
        case .vietnamese: return "Giảm mức sử dụng CPU khi không hoạt động"
        case .italian: return "Riduci CPU quando inattivo"
        case .portuguese: return "Reduzir o uso da CPU em inatividade"
        case .russian: return "Снижать нагрузку на ЦП при бездействии"
        case .polish: return "Obniżaj obciążenie procesora podczas bezczynności"
        }
    }
    
    static var reduceCPUSubtitle: String {
        switch lang {
        case .english: return "Stops audio engine after inactivity to reduce CPU usage.\nFirst sound after idle may have a tiny delay.\nSet to 'Never' to keep engine always running."
        case .spanish: return "Detiene el motor de audio tras la inactividad para reducir el uso de la CPU.\nEl primer sonido tras el reposo puede tener un leve retraso.\nUsa 'Nunca' para mantener el motor siempre activo."
        case .french: return "Arrête le moteur audio après inactivité pour réduire l'utilisation du CPU.\nLe premier son après inactivité peut avoir un léger délai.\nDéfinir sur \u{00AB} Jamais \u{00BB} pour maintenir le moteur toujours actif."
        case .chinese: return "闲置后停止音频引擎以降低 CPU 占用。\n空闲后的第一个声音可能会有轻微延迟。\n设置为「从不」以保持引擎始终运行。"
        case .japanese: return "非アクティブ時にオーディオエンジンを停止してCPU使用率を削減。\nアイドル後の最初のサウンドにわずかな遅延が生じる場合があります。\n「なし」に設定するとエンジンを常時稼働させます。"
        case .german: return "Stoppt die Audio-Engine nach Inaktivität, um die CPU-Auslastung zu reduzieren.\nNach dem Leerlauf kann der erste Ton eine kleine Verzögerung aufweisen.\nAuf 'Nie' setzen, um die Audio-Engine immer laufen zu lassen."
        case .vietnamese: return "Tắt âm thanh khi không dùng để giảm tải CPU.\nCó thể có chút độ trễ khi phát âm thanh trở lại.\nĐổi thành 'Không bao giờ' để giữ âm thanh hoạt động liên tục."
        case .italian: return "Ferma il motore audio in caso di inattività per ridurre l'uso della CPU.\nIl primo suono dopo l'inattività potrebbe avere un lieve ritardo.\nImposta su 'Mai' per mantenere il motore sempre attivo."
        case .portuguese: return "Interrompe o motor de áudio após inatividade para reduzir o uso da CPU.\nO primeiro som depois da pausa pode ter um pequeno atraso.\nDefina como \u{2018}Nunca\u{2019} para manter o motor sempre ativo."
        case .russian: return "Останавливает аудиодвижок при бездействии для снижения нагрузки на ЦП.\nПервый звук после бездействия может воспроизводиться с небольшой задержкой.\nВыберите «Никогда», чтобы аудиодвижок работал постоянно."
        case .polish: return "Zatrzymuje silnik audio po okresie bezczynności, aby zmniejszyć obciążenie procesora.\nPierwszy dźwięk po okresie bezczynności może mieć niewielkie opóźnienie.\nUstaw na „Nigdy”, aby silnik zawsze działał."
        }
    }
    
    static var seconds5: String {
        switch lang {
        case .english: return "5 seconds"
        case .spanish: return "5 segundos"
        case .french: return "5 secondes"
        case .chinese: return "5 秒"
        case .japanese: return "5秒"
        case .german: return "5 Sekunden"
        case .vietnamese: return "5 giây"
        case .italian: return "5 secondi"
        case .portuguese: return "5 segundos"
        case .russian: return "5 секунд"
        case .polish: return "5 sekund"
        }
    }
    
    static var seconds10: String {
        switch lang {
        case .english: return "10 seconds"
        case .spanish: return "10 segundos"
        case .french: return "10 secondes"
        case .chinese: return "10 秒"
        case .japanese: return "10秒"
        case .german: return "10 Sekunden"
        case .vietnamese: return "10 giây"
        case .italian: return "10 secondi"
        case .portuguese: return "10 segundos"
        case .russian: return "10 секунд"
        case .polish: return "10 sekund"
        }
    }
    
    static var seconds30: String {
        switch lang {
        case .english: return "30 seconds"
        case .spanish: return "30 segundos"
        case .french: return "30 secondes"
        case .chinese: return "30 秒"
        case .japanese: return "30秒"
        case .german: return "30 Sekunden"
        case .vietnamese: return "30 giây"
        case .italian: return "30 secondi"
        case .portuguese: return "30 segundos"
        case .russian: return "30 секунд"
        case .polish: return "30 sekund"
        }
    }
    
    static var minute1: String {
        switch lang {
        case .english: return "1 minute"
        case .spanish: return "1 minuto"
        case .french: return "1 minute"
        case .chinese: return "1 分钟"
        case .japanese: return "1分"
        case .german: return "1 Minute"
        case .vietnamese: return "1 phút"
        case .italian: return "1 minuto"
        case .portuguese: return "1 minuto"
        case .russian: return "1 минута"
        case .polish: return "1 minuta"
        }
    }
    
    static var minutes5: String {
        switch lang {
        case .english: return "5 minutes"
        case .spanish: return "5 minutos"
        case .french: return "5 minutes"
        case .chinese: return "5 分钟"
        case .japanese: return "5分"
        case .german: return "5 Minuten"
        case .vietnamese: return "5 phút"
        case .italian: return "5 minuti"
        case .portuguese: return "5 minutos"
        case .russian: return "5 минут"
        case .polish: return "5 minut"
        }
    }
    
    static var never: String {
        switch lang {
        case .english: return "Never"
        case .spanish: return "Nunca"
        case .french: return "Jamais"
        case .chinese: return "从不"
        case .japanese: return "なし"
        case .german: return "Nie"
        case .vietnamese: return "Không bao giờ"
        case .italian: return "Mai"
        case .portuguese: return "Nunca"
        case .russian: return "Никогда"
        case .polish: return "Nigdy"
        }
    }
    
    static var unknownDevice: String {
        switch lang {
        case .english: return "Unknown Device (Disconnected)"
        case .spanish: return "Dispositivo desconocido (Desconectado)"
        case .french: return "Périphérique inconnu (Déconnecté)"
        case .chinese: return "未知设备（已断开）"
        case .japanese: return "不明なデバイス（切断済み）"
        case .german: return "Unbekanntes Gerät (Getrennt)"
        case .vietnamese: return "Thiết bị không xác định (Đã ngắt kết nối)"
        case .italian: return "Dispositivo Sconosciuto (Disconnesso)"
        case .portuguese: return "Dispositivo desconhecido (desconectado)"
        case .russian: return "Неизвестное устройство (отключено)"
        case .polish: return "Nieznane urządzenie (Rozłączone)"
        }
    }
    
    static var keyboard: String {
        switch lang {
        case .english: return "Keyboard"
        case .spanish: return "Teclado"
        case .french: return "Clavier"
        case .chinese: return "键盘"
        case .japanese: return "キーボード"
        case .german: return "Tastatur"
        case .vietnamese: return "Bàn phím"
        case .italian: return "Tastiera"
        case .portuguese: return "Teclado"
        case .russian: return "Клавиатура"
        case .polish: return "Klawiatura"
        }
    }
    
    static var mouse: String {
        switch lang {
        case .english: return "Mouse"
        case .spanish: return "Ratón"
        case .french: return "Souris"
        case .chinese: return "鼠标"
        case .japanese: return "マウス"
        case .german: return "Maus"
        case .vietnamese: return "Chuột"
        case .italian: return "Mouse"
        case .portuguese: return "Mouse"
        case .russian: return "Мышь"
        case .polish: return "Mysz"
        }
    }
    
    static var mouseClickSound: String {
        switch lang {
        case .english: return "Play sound for mouse clicks"
        case .spanish: return "Reproducir sonido para clics del ratón"
        case .french: return "Jouer un son pour les clics de souris"
        case .chinese: return "播放鼠标点击声音"
        case .japanese: return "マウスクリックのサウンドを再生"
        case .german: return "Ton für Mausklicks aktivieren"
        case .vietnamese: return "Phát âm thanh nhấp chuột"
        case .italian: return "Riproduci suono per i clic del mouse"
        case .portuguese: return "Reproduzir som para cliques do mouse"
        case .russian: return "Воспроизводить звук при щелчках мыши"
        case .polish: return "Odtwarzaj dźwięk kliknięcia przycisku myszy"
        }
    }
    
    static var softenLoudPeaks: String {
        switch lang {
        case .english: return "Soften loud peaks"
        case .spanish: return "Suavizar los picos de volumen"
        case .french: return "Atténuer les pics de volume"
        case .chinese: return "柔化音量峰值"
        case .japanese: return "大きな音のピークを抑える"
        case .german: return "Lautstärkespitzen abmildern"
        case .vietnamese: return "Làm dịu các đỉnh âm lượng"
        case .italian: return "Attenua i picchi di volume"
        case .portuguese: return "Suavizar picos de volume"
        case .russian: return "Смягчать пики громкости"
        case .polish: return "Łagodź głośne szczyty"
        }
    }

    static var softenLoudPeaksSubtitle: String {
        switch lang {
        case .english: return "Reduces clipping when sounds overlap. Can change the tone of louder sounds"
        case .spanish: return "Reduce la distorsión cuando los sonidos se superponen. Puede cambiar el timbre de los sonidos más fuertes"
        case .french: return "Réduit l'écrêtage lorsque les sons se superposent. Peut modifier le timbre des sons les plus forts"
        case .chinese: return "减少声音重叠时的削波失真。可能改变较大声音的音色"
        case .japanese: return "音が重なったときのクリッピングを抑えます。大きな音の音色が変わることがあります"
        case .german: return "Verringert Übersteuerung bei überlappenden Tönen. Kann die Klangfarbe lauter Töne verändern"
        case .vietnamese: return "Giảm méo tiếng khi các âm thanh chồng lên nhau. Có thể thay đổi âm sắc của âm thanh lớn"
        case .italian: return "Riduce la distorsione quando i suoni si sovrappongono. Può cambiare il timbro dei suoni più forti"
        case .portuguese: return "Reduz a distorção quando os sons se sobrepõem. Pode alterar o timbre dos sons mais altos"
        case .russian: return "Уменьшает искажения при наложении звуков. Может менять тембр громких звуков"
        case .polish: return "Ogranicza przesterowanie, gdy dźwięki się nakładają. Może zmienić barwę głośniejszych dźwięków"
        }
    }

    static var constantVolume: String {
        switch lang {
        case .english: return "Constant volume"
        case .spanish: return "Volumen constante"
        case .french: return "Volume constant"
        case .chinese: return "恒定音量"
        case .japanese: return "音量を一定に保つ"
        case .german: return "Konstante Lautstärke"
        case .vietnamese: return "Âm lượng không đổi"
        case .italian: return "Volume costante"
        case .portuguese: return "Volume constante"
        case .russian: return "Постоянная громкость"
        case .polish: return "Stała głośność"
        }
    }

    static var constantVolumeSubtitle: String {
        switch lang {
        case .english: return "Keeps Thock at the same loudness when the system volume changes, up to +12 dB at low volume"
        case .spanish: return "Mantiene Thock con la misma intensidad cuando cambia el volumen del sistema, hasta +12 dB con volumen bajo"
        case .french: return "Garde Thock au même niveau quand le volume du système change, jusqu'à +12 dB à faible volume"
        case .chinese: return "系统音量变化时保持 Thock 的响度不变，低音量时最多提升 +12 dB"
        case .japanese: return "システム音量が変わっても Thock の大きさを保ちます。小音量時は最大 +12 dB"
        case .german: return "Hält Thock gleich laut, wenn sich die Systemlautstärke ändert, bei geringer Lautstärke bis zu +12 dB"
        case .vietnamese: return "Giữ Thock ở cùng độ lớn khi âm lượng hệ thống thay đổi, tối đa +12 dB khi âm lượng thấp"
        case .italian: return "Mantiene Thock allo stesso volume quando cambia il volume di sistema, fino a +12 dB a volume basso"
        case .portuguese: return "Mantém o Thock com a mesma intensidade quando o volume do sistema muda, até +12 dB com volume baixo"
        case .russian: return "Сохраняет громкость Thock при изменении системной громкости, до +12 дБ на низкой громкости"
        case .polish: return "Utrzymuje tę samą głośność Thock przy zmianie głośności systemu, do +12 dB przy niskiej głośności"
        }
    }

    static var spatialAudio: String {
        switch lang {
        case .english: return "Spatial audio"
        case .spanish: return "Audio espacial"
        case .french: return "Audio spatial"
        case .chinese: return "空间音频"
        case .japanese: return "空間オーディオ"
        case .german: return "3D-Audio"
        case .vietnamese: return "Âm thanh không gian"
        case .italian: return "Audio spaziale"
        case .portuguese: return "Áudio espacial"
        case .russian: return "Пространственное аудио"
        case .polish: return "Dźwięk przestrzenny"
        }
    }
    
    static var spatialAudioSubtitle: String {
        switch lang {
        case .english: return "Position sounds by key and cursor location. Best with headphones"
        case .spanish: return "Ubica los sonidos según la tecla y la posición del cursor. Mejor con auriculares"
        case .french: return "Positionne les sons selon la touche et l'emplacement du curseur. Idéal avec un casque"
        case .chinese: return "根据按键和光标位置定位声音。建议使用耳机"
        case .japanese: return "キーとカーソルの位置に応じてサウンドを定位。ヘッドフォン推奨"
        case .german: return "Positioniert Töne nach Taste und Zeigerposition. Am besten mit Kopfhörern"
        case .vietnamese: return "Định vị âm thanh theo vị trí phím và con trỏ. Tốt nhất khi dùng tai nghe"
        case .italian: return "Posiziona i suoni in base al tasto e alla posizione del cursore. Ideale con le cuffie"
        case .portuguese: return "Posiciona os sons pela tecla e pela posição do cursor. Melhor com fones de ouvido"
        case .russian: return "Расположение звуков соответствует положению клавиш и курсора. Лучше использовать наушники"
        case .polish: return "Umiejscawia dźwięki według położenia klawisza i kursora. Najlepiej brzmi na słuchawkach"
        }
    }
    
    static var spatialWidth: String {
        switch lang {
        case .english: return "Spatial width"
        case .spanish: return "Amplitud espacial"
        case .french: return "Largeur spatiale"
        case .chinese: return "空间宽度"
        case .japanese: return "空間の広さ"
        case .german: return "Räumliche Breite"
        case .vietnamese: return "Độ rộng không gian"
        case .italian: return "Ampiezza spaziale"
        case .portuguese: return "Largura espacial"
        case .russian: return "Ширина звуковой сцены"
        case .polish: return "Szerokość przestrzenna"
        }
    }
    
    static var spatialWidthSubtitle: String {
        switch lang {
        case .english: return "How far left and right sounds spread"
        case .spanish: return "Cuánto se extienden los sonidos a izquierda y derecha"
        case .french: return "Étendue des sons de gauche à droite"
        case .chinese: return "声音向左右两侧扩展的程度"
        case .japanese: return "サウンドが左右に広がる範囲"
        case .german: return "Wie weit sich Töne nach links und rechts verteilen"
        case .vietnamese: return "Mức độ âm thanh trải rộng sang trái và phải"
        case .italian: return "Quanto si estendono i suoni a sinistra e a destra"
        case .portuguese: return "O quanto os sons se espalham para a esquerda e a direita"
        case .russian: return "Насколько далеко звуки распространяются влево и вправо"
        case .polish: return "Jak szeroko dźwięki rozchodzą się w lewo i w prawo"
        }
    }
    
    static var autoEnableOnHeadphone: String {
        switch lang {
        case .english: return "Auto-enable on headphone"
        case .spanish: return "Activar automáticamente con auriculares"
        case .french: return "Activation automatique avec casque"
        case .chinese: return "连接耳机时自动启用"
        case .japanese: return "ヘッドフォン接続時に自動有効化"
        case .german: return "Automatisch aktivieren bei Kopfhörern"
        case .vietnamese: return "Tự động bật khi kết nối tai nghe"
        case .italian: return "Attiva automaticamente con le cuffie"
        case .portuguese: return "Ativar automaticamente com fones de ouvido"
        case .russian: return "Включать при подключении наушников"
        case .polish: return "Automatycznie aktywuj na słuchawkach"
        }
    }
    
    static var autoEnableOnHeadphoneSubtitle: String {
        switch lang {
        case .english: return "Automatically enable Thock when headphones are connected"
        case .spanish: return "Activa Thock automáticamente cuando se conectan auriculares"
        case .french: return "Activer automatiquement Thock lors de la connexion d'un casque audio"
        case .chinese: return "连接耳机时自动启用 Thock，断开时自动关闭"
        case .japanese: return "ヘッドフォン接続時にThockを自動で有効化"
        case .german: return "Thock automatisch aktivieren, wenn Kopfhörer angeschlossen werden"
        case .vietnamese: return "Tự bật Thock khi kết nối tai nghe, tắt khi ngắt kết nối tai nghe"
        case .italian: return "Attiva Thock automaticamente quando si connettono delle cuffie"
        case .portuguese: return "Ativa o Thock automaticamente quando você conecta os fones"
        case .russian: return "Автоматически включать Thock при подключении наушников"
        case .polish: return "Automatycznie aktywuje Thock kiedy słuchawki są podłączone"
        }
    }
    
    // MARK: - Shortcuts
    static var global: String {
        switch lang {
        case .english: return "Global"
        case .spanish: return "Global"
        case .french: return "Global"
        case .chinese: return "全局"
        case .japanese: return "グローバル"
        case .german: return "Universal"
        case .vietnamese: return "Toàn hệ thống"
        case .italian: return "Globale"
        case .portuguese: return "Global"
        case .russian: return "Глобальные"
        case .polish: return "Globalne"
        }
    }
    
    static var toggleThock: String {
        switch lang {
        case .english: return "Toggle Thock"
        case .spanish: return "Alternar Thock"
        case .french: return "Basculer Thock"
        case .chinese: return "开关 Thock"
        case .japanese: return "Thockの切り替え"
        case .german: return "Thock umschalten"
        case .vietnamese: return "Bật / tắt Thock"
        case .italian: return "Attiva/Disattiva Thock"
        case .portuguese: return "Alternar Thock"
        case .russian: return "Включить или выключить Thock"
        case .polish: return "Aktywuj / dezaktywuj Thock"
        }
    }
    
    static var toggleThockSubtitle: String {
        switch lang {
        case .english: return "Quickly enable or disable Thock from anywhere"
        case .spanish: return "Activa o desactiva Thock rápidamente desde cualquier lugar"
        case .french: return "Activer ou désactiver rapidement Thock depuis n'importe où"
        case .chinese: return "从任意位置快速启用或禁用 Thock"
        case .japanese: return "どこからでもThockを素早く有効/無効にする"
        case .german: return "Thock von überall schnell ein- oder ausschalten"
        case .vietnamese: return "Bật / tắt Thock nhanh từ bất kỳ đâu"
        case .italian: return "Abilita o disabilita rapidamente Thock da ovunque"
        case .portuguese: return "Ativar ou desativar o Thock rapidamente de qualquer lugar"
        case .russian: return "Быстро включать или выключать Thock из любого места"
        case .polish: return "Szybko aktywuj lub dezaktywuj Thock"
        }
    }
    
    // MARK: - Menu Bar
    static var pitch: String {
        switch lang {
        case .english: return "Pitch Variation"
        case .spanish: return "Variación de tono"
        case .french: return "Variation de tonalité"
        case .chinese: return "音调变化"
        case .japanese: return "ピッチの変化"
        case .german: return "Tonhöhenvariation"
        case .vietnamese: return "Biến tấu cao độ"
        case .italian: return "Variazione di tonalità"
        case .portuguese: return "Variação de tonalidade"
        case .russian: return "Изменение высоты тона"
        case .polish: return "Intonacja"
        }
    }
    
    static var pitchTooltip: String {
        switch lang {
        case .english: return "Each keystroke detunes itself a little - ± your chosen value. Keeps things human. Or haunted."
        case .spanish: return "Cada pulsación de tecla se desajusta un poco, ± el valor que elijas. Mantiene las cosas humanas. O embrujadas."
        case .french: return "Chaque frappe se désaccorde légèrement - ± la valeur choisie. Garde un petit côté humain. Ou carrément hanté."
        case .chinese: return "每次按键都会产生轻微的音调变化 - ± 您选择的值。让声音更自然，或者更诡异。"
        case .japanese: return "各キー入力が少しずつ音程を変える - ±選択した値。より人間らしく。または不気味に。"
        case .german: return "Jeder Tastenanschlag verstimmt sich leicht - ± um den ausgewählten Wert. Klingt natürlicher. Oder gespenstisch."
        case .vietnamese: return "Mỗi lần nhấn phím sẽ làm lệch cao độ dựa vào giá trị bạn chọn. Giữ cho âm thanh chân thực hoặc một chút méo mó."
        case .italian: return "Ad ogni battitura si scorda leggermente - ± del valore scelto. Rende il tutto più umano. O spettrale."
        case .portuguese: return "Cada tecla sai um pouquinho do tom — ± o valor que você escolher. Mais humano. Ou assombrado."
        case .russian: return "При каждом нажатии клавиши высота тона немного меняется в пределах ± выбранного значения. Звучит естественнее. Или загадочнее."
        case .polish: return "Każde naciśnięcie klawisza trochę się rozstraja – ± wybrana wartość. Utrzymuje ludzki charakter. Albo nawiedzony."
        }
    }
    
    static var quit: String {
        switch lang {
        case .english: return "Quit"
        case .spanish: return "Salir"
        case .french: return "Quitter"
        case .chinese: return "退出"
        case .japanese: return "終了"
        case .german: return "Beenden"
        case .vietnamese: return "Thoát"
        case .italian: return "Esci"
        case .portuguese: return "Sair"
        case .russian: return "Выйти"
        case .polish: return "Zamknij"
        }
    }
    
    static var version: String {
        switch lang {
        case .english: return "Version"
        case .spanish: return "Versión"
        case .french: return "Version"
        case .chinese: return "版本"
        case .japanese: return "バージョン"
        case .german: return "Version"
        case .vietnamese: return "Phiên bản"
        case .italian: return "Versione"
        case .portuguese: return "Versão"
        case .russian: return "Версия"
        case .polish: return "Wersja"
        }
    }
    
    static var quickSettings: String {
        switch lang {
        case .english: return "Quick Options..."
        case .spanish: return "Opciones..."
        case .french: return "Options rapides..."
        case .chinese: return "快捷选项..."
        case .japanese: return "クイックオプション..."
        case .german: return "Schnelloptionen..."
        case .vietnamese: return "Tùy chọn nhanh..."
        case .italian: return "Opzioni rapide..."
        case .portuguese: return "Opções rápidas..."
        case .russian: return "Быстрые настройки…"
        case .polish: return "Szybkie ustawienia..."
        }
    }
    
    static var settings: String {
        switch lang {
        case .english: return "Settings..."
        case .spanish: return "Configuración..."
        case .french: return "Paramètres..."
        case .chinese: return "设置..."
        case .japanese: return "設定..."
        case .german: return "Einstellungen..."
        case .vietnamese: return "Cài đặt..."
        case .italian: return "Impostazioni..."
        case .portuguese: return "Configurações..."
        case .russian: return "Настройки…"
        case .polish: return "Ustawienia..."
        }
    }
    
    static var releaseNotes: String {
        switch lang {
        case .english: return "About this version"
        case .spanish: return "Acerca de esta versión"
        case .french: return "À propos de cette version"
        case .chinese: return "关于此版本"
        case .japanese: return "このバージョンについて"
        case .german: return "Über diese Version"
        case .vietnamese: return "Xem thông tin phiên bản này"
        case .italian: return "Riguardo questa versione"
        case .portuguese: return "Sobre esta versão"
        case .russian: return "Об этой версии"
        case .polish: return "Informacje o tym wydaniu"
        }
    }
    
    static var updateAvailable: String {
        switch lang {
        case .english: return "New Version Is Available!"
        case .spanish: return "¡Está disponible una nueva versión!"
        case .french: return "Une nouvelle version est disponible !"
        case .chinese: return "有新版本可用！"
        case .japanese: return "新しいバージョンが利用可能です！"
        case .german: return "Eine neue Version ist verfügbar!"
        case .vietnamese: return "Đã có phiên bản mới!"
        case .italian: return "Nuova Versione Disponibile!"
        case .portuguese: return "Nova versão disponível!"
        case .russian: return "Доступна новая версия!"
        case .polish: return "Nowa wersja jest dostępna!"
        }
    }
    
    static var updateNow: String {
        switch lang {
        case .english: return "↺ Update Now"
        case .spanish: return "↺ Actualizar ahora"
        case .french: return "↺ Mettre à jour"
        case .chinese: return "↺ 立即更新"
        case .japanese: return "↺ 今すぐ更新"
        case .german: return "↺ Jetzt aktualisieren"
        case .vietnamese: return "↺ Cập nhật ngay"
        case .italian: return "↺ Aggiorna Ora"
        case .portuguese: return "↺ Atualizar agora"
        case .russian: return "↺ Обновить сейчас"
        case .polish: return "↺ Aktualizuj teraz"
        }
    }
    
    static var checkForUpdates: String {
        switch lang {
        case .english: return "Check for updates..."
        case .spanish: return "Buscar actualizaciones..."
        case .french: return "Vérifier les mises à jour..."
        case .chinese: return "检查更新..."
        case .japanese: return "アップデートを確認..."
        case .german: return "Nach Updates suchen..."
        case .vietnamese: return "Kiểm tra cập nhật..."
        case .italian: return "Verifica aggiornamenti..."
        case .portuguese: return "Procurar atualizações..."
        case .russian: return "Проверить обновления…"
        case .polish: return "Sprawdź aktualizacje..."
        }
    }
    
    // MARK: - Utilities
    
    static var utilities: String {
        switch lang {
        case .english: return "Utilities"
        case .spanish: return "Utilidades"
        case .french: return "Utilitaires"
        case .chinese: return "实用工具"
        case .japanese: return "ユーティリティ"
        case .german: return "Dienstprogramme"
        case .vietnamese: return "Tiện ích"
        case .italian: return "Utilità"
        case .portuguese: return "Utilitários"
        case .russian: return "Утилиты"
        case .polish: return "Narzędzia"
        }
    }
    
    static var keyboardCleaning: String {
        switch lang {
        case .english: return "Keyboard Cleaning"
        case .spanish: return "Limpieza de teclado"
        case .french: return "Nettoyage du clavier"
        case .chinese: return "键盘清洁"
        case .japanese: return "キーボードクリーニング"
        case .german: return "Tastatur reinigen"
        case .vietnamese: return "Vệ sinh bàn phím"
        case .italian: return "Pulizia tastiera"
        case .portuguese: return "Limpeza do teclado"
        case .russian: return "Чистка клавиатуры"
        case .polish: return "Czyszczenie klawiatury"
        }
    }
    
    static var blockKeyboardInput: String {
        switch lang {
        case .english: return "Block keyboard input"
        case .spanish: return "Bloquear entrada del teclado"
        case .french: return "Bloquer les saisies clavier"
        case .chinese: return "屏蔽键盘输入"
        case .japanese: return "キーボード入力をブロック"
        case .german: return "Tastatureingaben blockieren"
        case .vietnamese: return "Chặn đầu vào bàn phím"
        case .italian: return "Blocca input da tastiera"
        case .portuguese: return "Bloquear entrada do teclado"
        case .russian: return "Заблокировать ввод с клавиатуры"
        case .polish: return "Zablokuj klawiaturę"
        }
    }
    
    static var keyboardCleaningSubtitle: String {
        switch lang {
        case .english: return "Blocks all keyboard input so you can clean your keys without triggering any actions"
        case .spanish: return "Bloquea toda la entrada del teclado para que puedas limpiar las teclas sin activar acciones"
        case .french: return "Bloque toutes les saisies clavier pour nettoyer vos touches sans déclencher d'actions"
        case .chinese: return "屏蔽所有键盘输入，让您清洁按键时不会触发任何操作"
        case .japanese: return "キーボード入力をすべてブロックし、キーを掃除してもアクションが実行されません"
        case .german: return "Blockiert alle Tastatureingaben, damit du die Tasten reinigen kannst, ohne Aktionen auszulösen"
        case .vietnamese: return "Chặn toàn bộ đầu vào bàn phím để bạn có thể vệ sinh phím mà không kích hoạt thao tác nào"
        case .italian: return "Blocca tutti gli input della tastiera per pulire i tasti senza attivare azioni"
        case .portuguese: return "Bloqueia toda entrada do teclado para você limpar as teclas sem disparar nenhuma ação"
        case .russian: return "Блокирует ввод с клавиатуры, чтобы можно было почистить клавиши без случайного выполнения команд"
        case .polish: return "Blokuje działanie klawiatury, dzięki czemu możesz wyczyścić klawisze bez przypadkowego uruchamiania żadnych funkcji"
        }
    }
    
    static var cleaningModeNeedsAccessibility: String {
        switch lang {
        case .english: return "Accessibility access required"
        case .spanish: return "Se requiere acceso de Accesibilidad"
        case .french: return "Accès Accessibilité requis"
        case .chinese: return "需要辅助功能权限"
        case .japanese: return "アクセシビリティへのアクセスが必要です"
        case .german: return "Bedienungshilfen-Zugriff erforderlich"
        case .vietnamese: return "Cần quyền Trợ năng"
        case .italian: return "Accesso Accessibilità richiesto"
        case .portuguese: return "Acesso de Acessibilidade necessário"
        case .russian: return "Требуется универсальный доступ"
        case .polish: return "Wymagane uprawnienie Dostępność"
        }
    }

    static var cleaningModeNeedsAccessibilitySubtitle: String {
        switch lang {
        case .english: return "Blocking keyboard input needs Accessibility access. Key sounds only need Input Monitoring and keep working without it."
        case .spanish: return "Bloquear el teclado requiere acceso de Accesibilidad. Los sonidos de teclas solo necesitan Monitorización de entrada y siguen funcionando sin él."
        case .french: return "Le blocage du clavier nécessite l'accès Accessibilité. Les sons des touches n'ont besoin que de la surveillance de l'entrée et fonctionnent sans lui."
        case .chinese: return "屏蔽键盘输入需要辅助功能权限。按键音效只需要输入监控权限，没有辅助功能权限也能正常工作。"
        case .japanese: return "キーボード入力のブロックにはアクセシビリティへのアクセスが必要です。キー音は入力監視だけで動作し、アクセシビリティがなくても使えます。"
        case .german: return "Zum Blockieren der Tastatureingabe ist Bedienungshilfen-Zugriff nötig. Tastengeräusche brauchen nur die Eingabeüberwachung und funktionieren auch ohne ihn."
        case .vietnamese: return "Chặn bàn phím cần quyền Trợ năng. Âm thanh phím chỉ cần quyền Giám sát đầu vào và vẫn hoạt động khi không có quyền này."
        case .italian: return "Bloccare la tastiera richiede l'accesso Accessibilità. I suoni dei tasti richiedono solo il monitoraggio dell'input e funzionano anche senza."
        case .portuguese: return "Bloquear o teclado exige acesso de Acessibilidade. Os sons das teclas só precisam do Monitoramento de Entrada e continuam funcionando sem ele."
        case .russian: return "Для блокировки клавиатуры нужен универсальный доступ. Звукам клавиш достаточно мониторинга ввода, и без него они продолжают работать."
        case .polish: return "Blokowanie klawiatury wymaga uprawnienia Dostępność. Dźwięki klawiszy potrzebują tylko uprawnienia Monitorowanie wprowadzania i działają bez niego."
        }
    }

    static var diagnostics: String {
        switch lang {
        case .english: return "Diagnostics"
        case .spanish: return "Diagnóstico"
        case .french: return "Diagnostic"
        case .chinese: return "诊断"
        case .japanese: return "診断"
        case .german: return "Diagnose"
        case .vietnamese: return "Chẩn đoán"
        case .italian: return "Diagnostica"
        case .portuguese: return "Diagnóstico"
        case .russian: return "Диагностика"
        case .polish: return "Diagnostyka"
        }
    }

    static var exportDiagnostics: String {
        switch lang {
        case .english: return "Export diagnostics"
        case .spanish: return "Exportar diagnóstico"
        case .french: return "Exporter le diagnostic"
        case .chinese: return "导出诊断信息"
        case .japanese: return "診断情報を書き出す"
        case .german: return "Diagnose exportieren"
        case .vietnamese: return "Xuất thông tin chẩn đoán"
        case .italian: return "Esporta diagnostica"
        case .portuguese: return "Exportar diagnóstico"
        case .russian: return "Экспорт диагностики"
        case .polish: return "Eksportuj diagnostykę"
        }
    }

    static var exportDiagnosticsSubtitle: String {
        switch lang {
        case .english: return "Creates a text report about permissions, the audio output, settings and recent app logs to attach to a bug report. It contains no keystrokes or personal data."
        case .spanish: return "Crea un informe de texto sobre permisos, la salida de audio, los ajustes y los registros recientes de la app para adjuntarlo a un reporte de error. No contiene pulsaciones de teclas ni datos personales."
        case .french: return "Crée un rapport texte sur les autorisations, la sortie audio, les réglages et les journaux récents de l'app, à joindre à un signalement de bug. Il ne contient ni frappes ni données personnelles."
        case .chinese: return "生成一份包含权限、音频输出、设置和应用近期日志的文本报告，可附在错误报告中。报告不包含任何按键内容或个人数据。"
        case .japanese: return "権限、オーディオ出力、設定、アプリの最近のログをまとめたテキストレポートを作成し、不具合報告に添付できます。キー入力の内容や個人データは含まれません。"
        case .german: return "Erstellt einen Textbericht über Berechtigungen, die Audioausgabe, Einstellungen und die letzten App-Protokolle, den du einem Fehlerbericht beilegen kannst. Er enthält keine Tastenanschläge und keine persönlichen Daten."
        case .vietnamese: return "Tạo báo cáo văn bản về quyền, đầu ra âm thanh, cài đặt và nhật ký gần đây của ứng dụng để đính kèm vào báo cáo lỗi. Báo cáo không chứa nội dung phím gõ hay dữ liệu cá nhân."
        case .italian: return "Crea un report di testo su permessi, uscita audio, impostazioni e log recenti dell'app da allegare a una segnalazione di bug. Non contiene battiture né dati personali."
        case .portuguese: return "Cria um relatório de texto sobre permissões, saída de áudio, ajustes e registros recentes do app para anexar a um relato de bug. Não contém teclas digitadas nem dados pessoais."
        case .russian: return "Создаёт текстовый отчёт о разрешениях, аудиовыходе, настройках и последних журналах приложения, который можно приложить к сообщению об ошибке. Он не содержит нажатий клавиш и личных данных."
        case .polish: return "Tworzy raport tekstowy o uprawnieniach, wyjściu audio, ustawieniach i ostatnich logach aplikacji, który możesz dołączyć do zgłoszenia błędu. Nie zawiera naciśnięć klawiszy ani danych osobowych."
        }
    }

    static var diagnosticsSaveButton: String {
        switch lang {
        case .english: return "Save…"
        case .spanish: return "Guardar…"
        case .french: return "Enregistrer…"
        case .chinese: return "保存…"
        case .japanese: return "保存…"
        case .german: return "Sichern …"
        case .vietnamese: return "Lưu…"
        case .italian: return "Salva…"
        case .portuguese: return "Salvar…"
        case .russian: return "Сохранить…"
        case .polish: return "Zapisz…"
        }
    }

    static var diagnosticsCopyButton: String {
        switch lang {
        case .english: return "Copy"
        case .spanish: return "Copiar"
        case .french: return "Copier"
        case .chinese: return "拷贝"
        case .japanese: return "コピー"
        case .german: return "Kopieren"
        case .vietnamese: return "Sao chép"
        case .italian: return "Copia"
        case .portuguese: return "Copiar"
        case .russian: return "Копировать"
        case .polish: return "Kopiuj"
        }
    }

    static var diagnosticsSaved: String {
        switch lang {
        case .english: return "Report saved to ~/Library/Logs/Thock and shown in Finder."
        case .spanish: return "Informe guardado en ~/Library/Logs/Thock y mostrado en el Finder."
        case .french: return "Rapport enregistré dans ~/Library/Logs/Thock et affiché dans le Finder."
        case .chinese: return "报告已保存到 ~/Library/Logs/Thock 并在访达中显示。"
        case .japanese: return "レポートを ~/Library/Logs/Thock に保存し、Finder で表示しました。"
        case .german: return "Bericht in ~/Library/Logs/Thock gesichert und im Finder angezeigt."
        case .vietnamese: return "Đã lưu báo cáo vào ~/Library/Logs/Thock và hiển thị trong Finder."
        case .italian: return "Report salvato in ~/Library/Logs/Thock e mostrato nel Finder."
        case .portuguese: return "Relatório salvo em ~/Library/Logs/Thock e mostrado no Finder."
        case .russian: return "Отчёт сохранён в ~/Library/Logs/Thock и показан в Finder."
        case .polish: return "Raport zapisano w ~/Library/Logs/Thock i pokazano w Finderze."
        }
    }

    static var diagnosticsCopied: String {
        switch lang {
        case .english: return "Report copied to the clipboard."
        case .spanish: return "Informe copiado al portapapeles."
        case .french: return "Rapport copié dans le presse-papiers."
        case .chinese: return "报告已拷贝到剪贴板。"
        case .japanese: return "レポートをクリップボードにコピーしました。"
        case .german: return "Bericht in die Zwischenablage kopiert."
        case .vietnamese: return "Đã sao chép báo cáo vào bộ nhớ tạm."
        case .italian: return "Report copiato negli appunti."
        case .portuguese: return "Relatório copiado para a área de transferência."
        case .russian: return "Отчёт скопирован в буфер обмена."
        case .polish: return "Raport skopiowano do schowka."
        }
    }

    static var diagnosticsFailed: String {
        switch lang {
        case .english: return "The report could not be created. Try Copy instead."
        case .spanish: return "No se pudo crear el informe. Prueba con Copiar."
        case .french: return "Le rapport n'a pas pu être créé. Essayez plutôt Copier."
        case .chinese: return "无法创建报告。请改用“拷贝”。"
        case .japanese: return "レポートを作成できませんでした。代わりに「コピー」をお試しください。"
        case .german: return "Der Bericht konnte nicht erstellt werden. Versuche es stattdessen mit Kopieren."
        case .vietnamese: return "Không thể tạo báo cáo. Hãy thử Sao chép."
        case .italian: return "Impossibile creare il report. Prova invece con Copia."
        case .portuguese: return "Não foi possível criar o relatório. Tente Copiar."
        case .russian: return "Не удалось создать отчёт. Попробуйте «Копировать»."
        case .polish: return "Nie udało się utworzyć raportu. Spróbuj opcji Kopiuj."
        }
    }

    static var toggleCleaningMode: String {
        switch lang {
        case .english: return "Toggle Cleaning Mode"
        case .spanish: return "Alternar modo de limpieza"
        case .french: return "Activer le mode nettoyage"
        case .chinese: return "切换清洁模式"
        case .japanese: return "クリーニングモードの切替"
        case .german: return "Reinigungsmodus umschalten"
        case .vietnamese: return "Bật/tắt chế độ vệ sinh"
        case .italian: return "Attiva modalità pulizia"
        case .portuguese: return "Alternar modo de limpeza"
        case .russian: return "Переключить режим чистки"
        case .polish: return "Zablokuj / odblokuj klawiaturę"
        }
    }
    
    static var toggleCleaningModeSubtitle: String {
        switch lang {
        case .english: return "Keyboard shortcut to enable or disable keyboard cleaning mode"
        case .spanish: return "Atajo de teclado para activar o desactivar el modo de limpieza"
        case .french: return "Raccourci clavier pour activer ou désactiver le mode nettoyage"
        case .chinese: return "用于启用或禁用键盘清洁模式的快捷键"
        case .japanese: return "キーボードクリーニングモードの有効・無効を切り替えるショートカット"
        case .german: return "Tastenkombination zum Aktivieren oder Deaktivieren des Reinigungsmodus"
        case .vietnamese: return "Phím tắt để bật hoặc tắt chế độ vệ sinh bàn phím"
        case .italian: return "Scorciatoia da tastiera per attivare o disattivare la modalità pulizia"
        case .portuguese: return "Atalho para ativar ou desativar o modo de limpeza do teclado"
        case .russian: return "Сочетание клавиш для включения или выключения режима чистки клавиатуры"
        case .polish: return "Skrót klawiszowy służący do przełączania trybu czyszczenia klawiatury i czasowego zablokowania działania klawiatury"
        }
    }
    
    static var nextKeyboardSoundpack: String {
        switch lang {
        case .english: return "Next Keyboard Soundpack"
        case .spanish: return "Siguiente paquete de sonido de teclado"
        case .french: return "Pack de sons clavier suivant"
        case .chinese: return "下一个键盘音效包"
        case .japanese: return "次のキーボードサウンドパック"
        case .german: return "Nächstes Tastatur-Soundpack"
        case .vietnamese: return "Gói âm thanh bàn phím tiếp theo"
        case .italian: return "Pacchetto suoni tastiera successivo"
        case .portuguese: return "Próximo pacote de sons do teclado"
        case .russian: return "Следующий звуковой пакет клавиатуры"
        case .polish: return "Następny pakiet dźwięków klawiatury"
        }
    }

    static var nextKeyboardSoundpackSubtitle: String {
        switch lang {
        case .english: return "Switch to the next keyboard soundpack in the menu list"
        case .spanish: return "Cambiar al siguiente paquete de sonido de teclado de la lista del menú"
        case .french: return "Passer au pack de sons clavier suivant dans la liste du menu"
        case .chinese: return "切换到菜单列表中的下一个键盘音效包"
        case .japanese: return "メニューの一覧で次のキーボードサウンドパックに切り替えます"
        case .german: return "Zum nächsten Tastatur-Soundpack in der Menüliste wechseln"
        case .vietnamese: return "Chuyển sang gói âm thanh bàn phím tiếp theo trong danh sách menu"
        case .italian: return "Passa al pacchetto suoni tastiera successivo nell'elenco del menu"
        case .portuguese: return "Mudar para o próximo pacote de sons do teclado na lista do menu"
        case .russian: return "Переключиться на следующий звуковой пакет клавиатуры в списке меню"
        case .polish: return "Przełącz na następny pakiet dźwięków klawiatury z listy w menu"
        }
    }

    static var previousKeyboardSoundpack: String {
        switch lang {
        case .english: return "Previous Keyboard Soundpack"
        case .spanish: return "Paquete de sonido de teclado anterior"
        case .french: return "Pack de sons clavier précédent"
        case .chinese: return "上一个键盘音效包"
        case .japanese: return "前のキーボードサウンドパック"
        case .german: return "Vorheriges Tastatur-Soundpack"
        case .vietnamese: return "Gói âm thanh bàn phím trước"
        case .italian: return "Pacchetto suoni tastiera precedente"
        case .portuguese: return "Pacote de sons do teclado anterior"
        case .russian: return "Предыдущий звуковой пакет клавиатуры"
        case .polish: return "Poprzedni pakiet dźwięków klawiatury"
        }
    }

    static var previousKeyboardSoundpackSubtitle: String {
        switch lang {
        case .english: return "Switch to the previous keyboard soundpack in the menu list"
        case .spanish: return "Cambiar al paquete de sonido de teclado anterior de la lista del menú"
        case .french: return "Revenir au pack de sons clavier précédent dans la liste du menu"
        case .chinese: return "切换到菜单列表中的上一个键盘音效包"
        case .japanese: return "メニューの一覧で前のキーボードサウンドパックに切り替えます"
        case .german: return "Zum vorherigen Tastatur-Soundpack in der Menüliste wechseln"
        case .vietnamese: return "Chuyển về gói âm thanh bàn phím trước trong danh sách menu"
        case .italian: return "Passa al pacchetto suoni tastiera precedente nell'elenco del menu"
        case .portuguese: return "Mudar para o pacote de sons do teclado anterior na lista do menu"
        case .russian: return "Переключиться на предыдущий звуковой пакет клавиатуры в списке меню"
        case .polish: return "Przełącz na poprzedni pakiet dźwięków klawiatury z listy w menu"
        }
    }

    static var grantAccess: String {
        switch lang {
        case .english: return "Grant Access"
        case .spanish: return "Conceder acceso"
        case .french: return "Accorder l'accès"
        case .chinese: return "授予访问权限"
        case .japanese: return "アクセスを許可"
        case .german: return "Zugriff gewähren"
        case .vietnamese: return "Cấp quyền truy cập"
        case .italian: return "Concedi accesso"
        case .portuguese: return "Conceder acesso"
        case .russian: return "Предоставить доступ"
        case .polish: return "Zezwól na dostęp"
        }
    }
    
    static var missingPermissions: String {
        switch lang {
        case .english: return "⚠️ Missing Permissions"
        case .spanish: return "⚠️ Sin permisos"
        case .french: return "⚠️ Permissions manquantes"
        case .chinese: return "⚠️ 缺少权限"
        case .japanese: return "⚠️ 権限不足"
        case .german: return "⚠️ Keine Berechtigungen"
        case .vietnamese: return "⚠️ Thiếu quyền truy cập"
        case .italian: return "⚠️ Permessi mancanti"
        case .portuguese: return "⚠️ Permissões ausentes"
        case .russian: return "⚠️ Отсутствуют разрешения"
        case .polish: return "⚠️ Brakujące uprawnienia"
        }
    }
    
    static var openDocs: String {
        switch lang {
        case .english: return "Open docs"
        case .spanish: return "Abrir docs"
        case .french: return "Ouvrir les docs"
        case .chinese: return "打开文档"
        case .japanese: return "Docsを開く"
        case .german: return "Docs öffnen"
        case .vietnamese: return "Mở tài liệu"
        case .italian: return "Apri docs"
        case .portuguese: return "Abrir documentação"
        case .russian: return "Открыть документацию"
        case .polish: return "Otwórz dokumentację"
        }
    }

    // MARK: - Key Overlay

    static var keyOverlay: String {
        switch lang {
        case .english: return "Key Overlay"
        case .spanish: return "Teclado flotante"
        case .french: return "Clavier flottant"
        case .chinese: return "键盘可视化"
        case .japanese: return "キーオーバーレイ"
        case .german: return "Tastatur-Overlay"
        case .vietnamese: return "Hiển thị phím"
        case .italian: return "Overlay tastiera"
        case .portuguese: return "Teclado flutuante"
        case .russian: return "Экранная клавиатура"
        case .polish: return "Nakładka klawiatury"
        }
    }

    static var keyOverlayMenu: String {
        switch lang {
        case .english: return "Key Overlay…"
        case .spanish: return "Teclado flotante…"
        case .french: return "Clavier flottant…"
        case .chinese: return "键盘可视化…"
        case .japanese: return "キーオーバーレイ…"
        case .german: return "Tastatur-Overlay…"
        case .vietnamese: return "Hiển thị phím…"
        case .italian: return "Overlay tastiera…"
        case .portuguese: return "Teclado flutuante…"
        case .russian: return "Экранная клавиатура…"
        case .polish: return "Nakładka klawiatury…"
        }
    }

    static var keyOverlayShow: String {
        switch lang {
        case .english: return "Enable Key Overlay"
        case .spanish: return "Activar visualización de teclas"
        case .french: return "Activer la visualisation des touches"
        case .chinese: return "启用键盘可视化"
        case .japanese: return "キーオーバーレイを有効化"
        case .german: return "Tastatur-Overlay aktivieren"
        case .vietnamese: return "Bật hiển thị phím"
        case .italian: return "Attiva overlay tasti"
        case .portuguese: return "Ativar sobreposição de teclas"
        case .russian: return "Включить отображение клавиш"
        case .polish: return "Włącz nakładkę klawiatury"
        }
    }

    static var keyOverlayShowSubtitle: String {
        switch lang {
        case .english: return "Visualizes the keys you press"
        case .spanish: return "Muestra las teclas que pulsas"
        case .french: return "Visualise les touches pressées"
        case .chinese: return "实时显示按下的键"
        case .japanese: return "押したキーを表示"
        case .german: return "Zeigt gedrückte Tasten an"
        case .vietnamese: return "Hiển thị phím bạn nhấn"
        case .italian: return "Mostra i tasti che premi"
        case .portuguese: return "Mostra as teclas que você pressiona"
        case .russian: return "Показывает нажимаемые клавиши"
        case .polish: return "Pokazuje naciskane klawisze"
        }
    }

    static var keyOverlayClickThrough: String {
        switch lang {
        case .english: return "Click Through"
        case .spanish: return "Clic a través"
        case .french: return "Clic à travers"
        case .chinese: return "点击穿透"
        case .japanese: return "クリックを透過"
        case .german: return "Klickdurchlässig"
        case .vietnamese: return "Nhấp xuyên qua"
        case .italian: return "Clic attraverso"
        case .portuguese: return "Clique através"
        case .russian: return "Прозрачность для кликов"
        case .polish: return "Przepuszczanie kliknięć"
        }
    }

    static var keyOverlayClickThroughSubtitle: String {
        switch lang {
        case .english: return "Mouse ignores the keyboard; show the control bar (assign a shortcut in Settings) to drag it"
        case .spanish: return "El ratón ignora el teclado; muestra la barra de control (asigna un atajo en Ajustes) para arrastrarlo"
        case .french: return "La souris ignore le clavier ; affichez la barre de contrôle (assignez un raccourci dans Réglages) pour le déplacer"
        case .chinese: return "开启后鼠标完全忽略小键盘；可先在设置中为控制条指定快捷键，呼出后即可拖动"
        case .japanese: return "マウス操作を受け付けません。設定でショートカットを割り当て、コントロールバーを表示してドラッグできます"
        case .german: return "Maus ignoriert die Tastatur; Steuerleiste einblenden (Kurzbefehl in den Einstellungen zuweisen) zum Verschieben"
        case .vietnamese: return "Chuột bỏ qua bàn phím; hiện thanh điều khiển (gán phím tắt trong Cài đặt) để kéo"
        case .italian: return "Il mouse ignora la tastiera; mostra la barra di controllo (assegna una scorciatoia in Impostazioni) per trascinarla"
        case .portuguese: return "O mouse ignora o teclado; mostre a barra de controle (atribua um atalho em Ajustes) para arrastá-lo"
        case .russian: return "Мышь игнорирует клавиатуру; откройте панель управления (назначьте сочетание в Настройках) для перетаскивания"
        case .polish: return "Mysz ignoruje klawiaturę; aby ją przeciągnąć, pokaż pasek sterowania (przypisz skrót w Ustawieniach)"
        }
    }

    static var keyOverlayLightTheme: String {
        switch lang {
        case .english: return "Light Theme"
        case .spanish: return "Tema claro"
        case .french: return "Thème clair"
        case .chinese: return "浅色主题"
        case .japanese: return "ライトテーマ"
        case .german: return "Helles Thema"
        case .vietnamese: return "Giao diện sáng"
        case .italian: return "Tema chiaro"
        case .portuguese: return "Tema claro"
        case .russian: return "Светлая тема"
        case .polish: return "Jasny motyw"
        }
    }

    static var keyOverlayLightThemeSubtitle: String {
        switch lang {
        case .english: return "White keyboard style"
        case .spanish: return "Estilo de teclado blanco"
        case .french: return "Style de clavier blanc"
        case .chinese: return "白底键盘样式"
        case .japanese: return "白背景のキーボード"
        case .german: return "Weißer Tastatur-Stil"
        case .vietnamese: return "Kiểu bàn phím nền trắng"
        case .italian: return "Stile tastiera bianca"
        case .portuguese: return "Estilo de teclado branco"
        case .russian: return "Белый стиль клавиатуры"
        case .polish: return "Biały styl klawiatury"
        }
    }

    static var keyOverlayScale: String {
        switch lang {
        case .english: return "Scale"
        case .spanish: return "Escala"
        case .french: return "Échelle"
        case .chinese: return "缩放"
        case .japanese: return "拡大縮小"
        case .german: return "Skalierung"
        case .vietnamese: return "Tỷ lệ"
        case .italian: return "Scala"
        case .portuguese: return "Escala"
        case .russian: return "Масштаб"
        case .polish: return "Skala"
        }
    }

    static var keyOverlayOpacity: String {
        switch lang {
        case .english: return "Opacity"
        case .spanish: return "Opacidad"
        case .french: return "Opacité"
        case .chinese: return "不透明度"
        case .japanese: return "不透明度"
        case .german: return "Deckkraft"
        case .vietnamese: return "Độ mờ"
        case .italian: return "Opacità"
        case .portuguese: return "Opacidade"
        case .russian: return "Непрозрачность"
        case .polish: return "Krycie"
        }
    }

    static var keyOverlayPosition: String {
        switch lang {
        case .english: return "Position"
        case .spanish: return "Posición"
        case .french: return "Position"
        case .chinese: return "位置"
        case .japanese: return "位置"
        case .german: return "Position"
        case .vietnamese: return "Vị trí"
        case .italian: return "Posizione"
        case .portuguese: return "Posição"
        case .russian: return "Положение"
        case .polish: return "Położenie"
        }
    }

    static var keyOverlayPositionSubtitle: String {
        switch lang {
        case .english: return "Long-press the keyboard to drag it, or use the control bar shortcut"
        case .spanish: return "Mantén pulsado el teclado para arrastrarlo, o usa el atajo de la barra de control"
        case .french: return "Maintenez le clavier pour le déplacer, ou utilisez le raccourci de la barre de contrôle"
        case .chinese: return "长按小键盘拖动；或使用控制条快捷键呼出后拖动"
        case .japanese: return "キーボードを長押ししてドラッグ、またはコントロールバーのショートカットを使用"
        case .german: return "Tastatur gedrückt halten zum Verschieben oder den Steuerleisten-Kurzbefehl nutzen"
        case .vietnamese: return "Nhấn giữ bàn phím để kéo, hoặc dùng phím tắt thanh điều khiển"
        case .italian: return "Tieni premuta la tastiera per trascinarla, o usa la scorciatoia della barra di controllo"
        case .portuguese: return "Pressione e segure o teclado para arrastá-lo, ou use o atalho da barra de controle"
        case .russian: return "Удерживайте клавиатуру для перетаскивания или используйте сочетание панели управления"
        case .polish: return "Przytrzymaj klawiaturę, aby ją przeciągnąć, lub użyj skrótu paska sterowania"
        }
    }

    static var keyOverlayResetPosition: String {
        switch lang {
        case .english: return "Reset Position"
        case .spanish: return "Restablecer posición"
        case .french: return "Réinitialiser la position"
        case .chinese: return "重置位置"
        case .japanese: return "位置をリセット"
        case .german: return "Position zurücksetzen"
        case .vietnamese: return "Đặt lại vị trí"
        case .italian: return "Ripristina posizione"
        case .portuguese: return "Redefinir posição"
        case .russian: return "Сбросить положение"
        case .polish: return "Przywróć położenie"
        }
    }

    static var keyOverlayZoomIn: String {
        switch lang {
        case .english: return "Zoom In"
        case .spanish: return "Ampliar"
        case .french: return "Agrandir"
        case .chinese: return "放大"
        case .japanese: return "拡大"
        case .german: return "Vergrößern"
        case .vietnamese: return "Phóng to"
        case .italian: return "Ingrandisci"
        case .portuguese: return "Ampliar"
        case .russian: return "Увеличить"
        case .polish: return "Powiększ"
        }
    }

    static var keyOverlayZoomOut: String {
        switch lang {
        case .english: return "Zoom Out"
        case .spanish: return "Reducir"
        case .french: return "Réduire"
        case .chinese: return "缩小"
        case .japanese: return "縮小"
        case .german: return "Verkleinern"
        case .vietnamese: return "Thu nhỏ"
        case .italian: return "Riduci"
        case .portuguese: return "Reduzir"
        case .russian: return "Уменьшить"
        case .polish: return "Pomniejsz"
        }
    }

    static var keyOverlayOpacityUp: String {
        switch lang {
        case .english: return "Increase Opacity"
        case .spanish: return "Aumentar opacidad"
        case .french: return "Augmenter l'opacité"
        case .chinese: return "提高不透明度"
        case .japanese: return "不透明度を上げる"
        case .german: return "Deckkraft erhöhen"
        case .vietnamese: return "Tăng độ mờ"
        case .italian: return "Aumenta opacità"
        case .portuguese: return "Aumentar opacidade"
        case .russian: return "Увеличить непрозрачность"
        case .polish: return "Zwiększ krycie"
        }
    }

    static var keyOverlayOpacityDown: String {
        switch lang {
        case .english: return "Decrease Opacity"
        case .spanish: return "Reducir opacidad"
        case .french: return "Réduire l'opacité"
        case .chinese: return "降低不透明度"
        case .japanese: return "不透明度を下げる"
        case .german: return "Deckkraft verringern"
        case .vietnamese: return "Giảm độ mờ"
        case .italian: return "Riduci opacità"
        case .portuguese: return "Reduzir opacidade"
        case .russian: return "Уменьшить непрозрачность"
        case .polish: return "Zmniejsz krycie"
        }
    }

    static var keyOverlayDone: String {
        switch lang {
        case .english: return "Done"
        case .spanish: return "Listo"
        case .french: return "Terminé"
        case .chinese: return "完成"
        case .japanese: return "完了"
        case .german: return "Fertig"
        case .vietnamese: return "Xong"
        case .italian: return "Fine"
        case .portuguese: return "Concluído"
        case .russian: return "Готово"
        case .polish: return "Gotowe"
        }
    }

    static var keyOverlayThemeToggle: String {
        switch lang {
        case .english: return "Toggle light/dark theme"
        case .spanish: return "Cambiar tema claro/oscuro"
        case .french: return "Basculer thème clair/sombre"
        case .chinese: return "切换浅色/深色主题"
        case .japanese: return "ライト/ダークテーマ切替"
        case .german: return "Helles/dunkles Thema wechseln"
        case .vietnamese: return "Chuyển giao diện sáng/tối"
        case .italian: return "Cambia tema chiaro/scuro"
        case .portuguese: return "Alternar tema claro/escuro"
        case .russian: return "Переключить светлую/тёмную тему"
        case .polish: return "Przełącz motyw jasny/ciemny"
        }
    }

    static var keyOverlayClickThroughOnHint: String {
        switch lang {
        case .english: return "Click-through on (click to disable)"
        case .spanish: return "Clic a través activado (clic para desactivar)"
        case .french: return "Clic à travers activé (cliquer pour désactiver)"
        case .chinese: return "点击穿透已开（点击关闭）"
        case .japanese: return "クリック透過オン（クリックでオフ）"
        case .german: return "Klickdurchlässig an (Klick zum Aus)"
        case .vietnamese: return "Đang bật nhấp xuyên (nhấp để tắt)"
        case .italian: return "Clic attraverso attivo (clic per disattivare)"
        case .portuguese: return "Clique através ativado (clique para desativar)"
        case .russian: return "Клики сквозь: вкл (нажмите, чтобы выкл)"
        case .polish: return "Przepuszczanie kliknięć włączone (kliknij, aby wyłączyć)"
        }
    }

    static var keyOverlayClickThroughOffHint: String {
        switch lang {
        case .english: return "Click-through off (click to enable)"
        case .spanish: return "Clic a través desactivado (clic para activar)"
        case .french: return "Clic à travers désactivé (cliquer pour activer)"
        case .chinese: return "点击穿透已关（点击开启）"
        case .japanese: return "クリック透過オフ（クリックでオン）"
        case .german: return "Klickdurchlässig aus (Klick zum An)"
        case .vietnamese: return "Đang tắt nhấp xuyên (nhấp để bật)"
        case .italian: return "Clic attraverso disattivato (clic per attivare)"
        case .portuguese: return "Clique através desativado (clique para ativar)"
        case .russian: return "Клики сквозь: выкл (нажмите, чтобы вкл)"
        case .polish: return "Przepuszczanie kliknięć wyłączone (kliknij, aby włączyć)"
        }
    }

    static var keyOverlayShortcutSubtitle: String {
        switch lang {
        case .english: return "Show/hide the floating keyboard (default ⌃⌥K)"
        case .spanish: return "Mostrar/ocultar el teclado flotante (⌃⌥K por defecto)"
        case .french: return "Afficher/masquer le clavier flottant (⌃⌥K par défaut)"
        case .chinese: return "显示/隐藏悬浮小键盘（默认 ⌃⌥K）"
        case .japanese: return "フローティングキーボードの表示/非表示（デフォルト⌃⌥K）"
        case .german: return "Schwebende Tastatur ein-/ausblenden (Standard ⌃⌥K)"
        case .vietnamese: return "Hiện/ẩn bàn phím nổi (mặc định ⌃⌥K)"
        case .italian: return "Mostra/nascondi la tastiera fluttuante (predefinito ⌃⌥K)"
        case .portuguese: return "Mostrar/ocultar o teclado flutuante (padrão ⌃⌥K)"
        case .russian: return "Показать/скрыть экранную клавиатуру (по умолчанию ⌃⌥K)"
        case .polish: return "Pokaż/ukryj pływającą klawiaturę (domyślnie ⌃⌥K)"
        }
    }

    static var keyOverlayControls: String {
        switch lang {
        case .english: return "Keyboard Control Bar"
        case .spanish: return "Barra de control del teclado"
        case .french: return "Barre de contrôle du clavier"
        case .chinese: return "键盘控制条"
        case .japanese: return "キーボードコントロールバー"
        case .german: return "Tastatur-Steuerleiste"
        case .vietnamese: return "Thanh điều khiển bàn phím"
        case .italian: return "Barra di controllo tastiera"
        case .portuguese: return "Barra de controle do teclado"
        case .russian: return "Панель управления клавиатурой"
        case .polish: return "Pasek sterowania klawiatury"
        }
    }

    static var keyOverlayControlsSubtitle: String {
        switch lang {
        case .english: return "Summon/dismiss the control bar (default ⌃⌥L)"
        case .spanish: return "Mostrar/ocultar la barra de control (⌃⌥L por defecto)"
        case .french: return "Afficher/masquer la barre de contrôle (⌃⌥L par défaut)"
        case .chinese: return "呼出/收起键盘可视化的控制条（默认 ⌃⌥L）"
        case .japanese: return "コントロールバーの表示/非表示（デフォルト⌃⌥L）"
        case .german: return "Steuerleiste ein-/ausblenden (Standard ⌃⌥L)"
        case .vietnamese: return "Hiện/ẩn thanh điều khiển (mặc định ⌃⌥L)"
        case .italian: return "Mostra/nascondi la barra di controllo (predefinito ⌃⌥L)"
        case .portuguese: return "Mostrar/ocultar a barra de controle (padrão ⌃⌥L)"
        case .russian: return "Показать/скрыть панель управления (по умолчанию ⌃⌥L)"
        case .polish: return "Przywołaj/ukryj pasek sterowania (domyślnie ⌃⌥L)"
        }
    }

    static var keyOverlayDisplayMode: String {
        switch lang {
        case .english: return "Display Mode"
        case .spanish: return "Modo de visualización"
        case .french: return "Mode d'affichage"
        case .chinese: return "显示模式"
        case .japanese: return "表示モード"
        case .german: return "Anzeigemodus"
        case .vietnamese: return "Chế độ hiển thị"
        case .italian: return "Modalità di visualizzazione"
        case .portuguese: return "Modo de exibição"
        case .russian: return "Режим отображения"
        case .polish: return "Tryb wyświetlania"
        }
    }

    static var keyOverlayDisplayModeSubtitle: String {
        switch lang {
        case .english: return "Show pressed keys briefly at the center of the screen instead of the full keyboard"
        case .spanish: return "Muestra las teclas pulsadas brevemente en el centro de la pantalla en lugar del teclado completo"
        case .french: return "Affiche brièvement les touches pressées au centre de l'écran au lieu du clavier complet"
        case .chinese: return "不显示完整键盘，按下的键在屏幕中央短暂显示"
        case .japanese: return "フルキーボードの代わりに押したキーを画面中央に一瞬表示"
        case .german: return "Zeigt gedrückte Tasten kurz in der Bildschirmmitte statt der ganzen Tastatur"
        case .vietnamese: return "Hiển thị phím đang nhấn ngắn gọn ở giữa màn hình thay vì bàn phím đầy đủ"
        case .italian: return "Mostra brevemente i tasti premuti al centro dello schermo invece della tastiera completa"
        case .portuguese: return "Mostra brevemente as teclas pressionadas no centro da tela em vez do teclado completo"
        case .russian: return "Кратко показывает нажатые клавиши в центре экрана вместо полной клавиатуры"
        case .polish: return "Pokazuj naciśnięte klawisze przez chwilę na środku ekranu zamiast całej klawiatury"
        }
    }

    static var keyOverlayModeKeyboard: String {
        switch lang {
        case .english: return "Full Keyboard"
        case .spanish: return "Teclado completo"
        case .french: return "Clavier complet"
        case .chinese: return "完整键盘"
        case .japanese: return "フルキーボード"
        case .german: return "Ganze Tastatur"
        case .vietnamese: return "Bàn phím đầy đủ"
        case .italian: return "Tastiera completa"
        case .portuguese: return "Teclado completo"
        case .russian: return "Полная клавиатура"
        case .polish: return "Cała klawiatura"
        }
    }

    static var keyOverlayModeHud: String {
        switch lang {
        case .english: return "Key HUD"
        case .spanish: return "HUD de teclas"
        case .french: return "HUD des touches"
        case .chinese: return "按键提示"
        case .japanese: return "キーHUD"
        case .german: return "Tasten-HUD"
        case .vietnamese: return "HUD phím"
        case .italian: return "HUD tasti"
        case .portuguese: return "HUD de teclas"
        case .russian: return "HUD клавиш"
        case .polish: return "HUD klawiszy"
        }
    }

    static var keyOverlayHudPosition: String {
        switch lang {
        case .english: return "HUD Position"
        case .spanish: return "Posición del HUD"
        case .french: return "Position du HUD"
        case .chinese: return "按键提示位置"
        case .japanese: return "HUDの位置"
        case .german: return "HUD-Position"
        case .vietnamese: return "Vị trí HUD"
        case .italian: return "Posizione HUD"
        case .portuguese: return "Posição do HUD"
        case .russian: return "Положение HUD"
        case .polish: return "Położenie HUD"
        }
    }

    static var keyOverlayHudPositionSubtitle: String {
        switch lang {
        case .english: return "Where the pressed keys appear on screen"
        case .spanish: return "Dónde aparecen las teclas pulsadas en la pantalla"
        case .french: return "Emplacement des touches pressées à l'écran"
        case .chinese: return "按下的键显示在屏幕的哪个位置"
        case .japanese: return "押したキーを画面のどこに表示するか"
        case .german: return "Wo gedrückte Tasten auf dem Bildschirm erscheinen"
        case .vietnamese: return "Vị trí hiển thị phím trên màn hình"
        case .italian: return "Dove appaiono i tasti premuti sullo schermo"
        case .portuguese: return "Onde as teclas pressionadas aparecem na tela"
        case .russian: return "Где на экране отображаются нажатые клавиши"
        case .polish: return "Miejsce na ekranie, w którym pojawiają się naciśnięte klawisze"
        }
    }

    // MARK: - Onboarding
    static var onboardingWelcomeTitle: String {
        switch lang {
        case .english: return "Welcome to Thock"
        case .spanish: return "Bienvenido a Thock"
        case .french: return "Bienvenue dans Thock"
        case .chinese: return "欢迎使用 Thock"
        case .japanese: return "Thock へようこそ"
        case .german: return "Willkommen bei Thock"
        case .vietnamese: return "Chào mừng đến với Thock"
        case .italian: return "Benvenuto in Thock"
        case .portuguese: return "Bem-vindo ao Thock"
        case .russian: return "Добро пожаловать в Thock"
        case .polish: return "Witaj w Thock"
        }
    }

    static var onboardingWelcomeBody: String {
        switch lang {
        case .english: return "Every key you press plays a real switch sound."
        case .spanish: return "Cada tecla que pulses suena como un switch real."
        case .french: return "Chaque touche pressée joue le son d'un vrai switch."
        case .chinese: return "你按下的每个键都会发出真实的轴体声音。"
        case .japanese: return "押したキーごとに本物のスイッチ音が鳴ります。"
        case .german: return "Jede Taste, die du drückst, klingt wie ein echter Switch."
        case .vietnamese: return "Mỗi phím bạn nhấn đều phát ra âm thanh switch thật."
        case .italian: return "Ogni tasto che premi suona come un vero switch."
        case .portuguese: return "Cada tecla que você pressiona toca o som de um switch real."
        case .russian: return "Каждая нажатая клавиша звучит как настоящий свитч."
        case .polish: return "Każdy naciśnięty klawisz odtwarza dźwięk prawdziwego przełącznika."
        }
    }

    static var onboardingStartTyping: String {
        switch lang {
        case .english: return "Start typing…"
        case .spanish: return "Empieza a escribir…"
        case .french: return "Commencez à taper…"
        case .chinese: return "开始输入…"
        case .japanese: return "入力してみてください…"
        case .german: return "Fang an zu tippen…"
        case .vietnamese: return "Hãy bắt đầu gõ…"
        case .italian: return "Inizia a digitare…"
        case .portuguese: return "Comece a digitar…"
        case .russian: return "Начните печатать…"
        case .polish: return "Zacznij pisać…"
        }
    }

    static var onboardingKeystrokes: String {
        switch lang {
        case .english: return "Keystrokes"
        case .spanish: return "Pulsaciones"
        case .french: return "Frappes"
        case .chinese: return "按键"
        case .japanese: return "キー入力"
        case .german: return "Tastenanschläge"
        case .vietnamese: return "Lần nhấn phím"
        case .italian: return "Battiture"
        case .portuguese: return "Teclas pressionadas"
        case .russian: return "Нажатия клавиш"
        case .polish: return "Naciśnięcia klawiszy"
        }
    }

    static var onboardingDownloadingFirstSound: String {
        switch lang {
        case .english: return "Downloading your first sound…"
        case .spanish: return "Descargando tu primer sonido…"
        case .french: return "Téléchargement de votre premier son…"
        case .chinese: return "正在下载你的第一个声音…"
        case .japanese: return "最初のサウンドをダウンロード中…"
        case .german: return "Dein erster Sound wird geladen…"
        case .vietnamese: return "Đang tải âm thanh đầu tiên…"
        case .italian: return "Download del tuo primo suono…"
        case .portuguese: return "Baixando seu primeiro som…"
        case .russian: return "Загрузка первого звука…"
        case .polish: return "Pobieranie pierwszego dźwięku…"
        }
    }

    static var onboardingCantDownloadSounds: String {
        switch lang {
        case .english: return "Can’t download sounds right now."
        case .spanish: return "No se pueden descargar sonidos ahora."
        case .french: return "Impossible de télécharger les sons pour le moment."
        case .chinese: return "暂时无法下载声音。"
        case .japanese: return "現在サウンドをダウンロードできません。"
        case .german: return "Sounds können gerade nicht geladen werden."
        case .vietnamese: return "Hiện không thể tải âm thanh."
        case .italian: return "Impossibile scaricare i suoni al momento."
        case .portuguese: return "Não é possível baixar sons agora."
        case .russian: return "Сейчас не удаётся загрузить звуки."
        case .polish: return "Nie można teraz pobrać dźwięków."
        }
    }

    static var onboardingTryAgain: String {
        switch lang {
        case .english: return "Try Again"
        case .spanish: return "Reintentar"
        case .french: return "Réessayer"
        case .chinese: return "重试"
        case .japanese: return "再試行"
        case .german: return "Erneut versuchen"
        case .vietnamese: return "Thử lại"
        case .italian: return "Riprova"
        case .portuguese: return "Tentar novamente"
        case .russian: return "Повторить"
        case .polish: return "Spróbuj ponownie"
        }
    }

    static var onboardingChooseSoundTitle: String {
        switch lang {
        case .english: return "Choose a sound"
        case .spanish: return "Elige un sonido"
        case .french: return "Choisissez un son"
        case .chinese: return "选择声音"
        case .japanese: return "サウンドを選択"
        case .german: return "Wähle einen Sound"
        case .vietnamese: return "Chọn âm thanh"
        case .italian: return "Scegli un suono"
        case .portuguese: return "Escolha um som"
        case .russian: return "Выберите звук"
        case .polish: return "Wybierz dźwięk"
        }
    }

    static var onboardingChooseSoundBody: String {
        switch lang {
        case .english: return "Navigate with ↑ and ↓. Click to download."
        case .spanish: return "Navega con ↑ y ↓. Haz clic para descargar."
        case .french: return "Naviguez avec ↑ et ↓. Cliquez pour télécharger."
        case .chinese: return "用 ↑ 和 ↓ 浏览。点按即可下载。"
        case .japanese: return "↑ と ↓ で移動。クリックでダウンロード。"
        case .german: return "Mit ↑ und ↓ navigieren. Zum Laden klicken."
        case .vietnamese: return "Di chuyển bằng ↑ và ↓. Nhấp để tải về."
        case .italian: return "Naviga con ↑ e ↓. Fai clic per scaricare."
        case .portuguese: return "Navegue com ↑ e ↓. Clique para baixar."
        case .russian: return "Перемещайтесь с помощью ↑ и ↓. Нажмите, чтобы скачать."
        case .polish: return "Poruszaj się klawiszami ↑ i ↓. Kliknij, aby pobrać."
        }
    }

    static var onboardingLoadingSoundpacks: String {
        switch lang {
        case .english: return "Loading soundpacks…"
        case .spanish: return "Cargando paquetes de sonido…"
        case .french: return "Chargement des packs de sons…"
        case .chinese: return "正在加载声音包…"
        case .japanese: return "サウンドパックを読み込み中…"
        case .german: return "Soundpacks werden geladen…"
        case .vietnamese: return "Đang tải gói âm thanh…"
        case .italian: return "Caricamento dei pacchetti audio…"
        case .portuguese: return "Carregando pacotes de som…"
        case .russian: return "Загрузка звуковых пакетов…"
        case .polish: return "Wczytywanie pakietów dźwięków…"
        }
    }

    static var onboardingNoSoundpacks: String {
        switch lang {
        case .english: return "No soundpacks available right now."
        case .spanish: return "No hay paquetes de sonido disponibles ahora."
        case .french: return "Aucun pack de sons disponible pour le moment."
        case .chinese: return "暂无可用的声音包。"
        case .japanese: return "現在利用できるサウンドパックはありません。"
        case .german: return "Gerade sind keine Soundpacks verfügbar."
        case .vietnamese: return "Hiện chưa có gói âm thanh nào."
        case .italian: return "Nessun pacchetto audio disponibile al momento."
        case .portuguese: return "Nenhum pacote de som disponível agora."
        case .russian: return "Сейчас нет доступных звуковых пакетов."
        case .polish: return "Brak dostępnych pakietów dźwięków."
        }
    }

    static var onboardingDownload: String {
        switch lang {
        case .english: return "Download"
        case .spanish: return "Descargar"
        case .french: return "Télécharger"
        case .chinese: return "下载"
        case .japanese: return "ダウンロード"
        case .german: return "Laden"
        case .vietnamese: return "Tải về"
        case .italian: return "Scarica"
        case .portuguese: return "Baixar"
        case .russian: return "Скачать"
        case .polish: return "Pobierz"
        }
    }

    static var onboardingSelected: String {
        switch lang {
        case .english: return "Selected"
        case .spanish: return "Seleccionado"
        case .french: return "Sélectionné"
        case .chinese: return "已选择"
        case .japanese: return "選択中"
        case .german: return "Ausgewählt"
        case .vietnamese: return "Đã chọn"
        case .italian: return "Selezionato"
        case .portuguese: return "Selecionado"
        case .russian: return "Выбрано"
        case .polish: return "Wybrany"
        }
    }

    static var onboardingNotDownloaded: String {
        switch lang {
        case .english: return "Not downloaded"
        case .spanish: return "No descargado"
        case .french: return "Non téléchargé"
        case .chinese: return "未下载"
        case .japanese: return "未ダウンロード"
        case .german: return "Nicht geladen"
        case .vietnamese: return "Chưa tải"
        case .italian: return "Non scaricato"
        case .portuguese: return "Não baixado"
        case .russian: return "Не загружено"
        case .polish: return "Nie pobrano"
        }
    }

    static var onboardingAccessTitle: String {
        switch lang {
        case .english: return "Allow Input Monitoring"
        case .spanish: return "Permitir Monitorización de entrada"
        case .french: return "Autoriser la surveillance de l'entrée"
        case .chinese: return "允许输入监控"
        case .japanese: return "入力監視を許可"
        case .german: return "Eingabeüberwachung erlauben"
        case .vietnamese: return "Cho phép Giám sát đầu vào"
        case .italian: return "Consenti il monitoraggio dell'input"
        case .portuguese: return "Permitir Monitoramento de Entrada"
        case .russian: return "Разрешите мониторинг ввода"
        case .polish: return "Zezwól na monitorowanie wprowadzania"
        }
    }

    static var onboardingAccessBody: String {
        switch lang {
        case .english: return "Thock only reads key events. It never records, stores, or transmits your keystrokes."
        case .spanish: return "Thock solo lee eventos de teclado. Nunca graba, guarda ni transmite tus pulsaciones."
        case .french: return "Thock lit uniquement les événements clavier. Il n'enregistre, ne stocke et ne transmet jamais vos frappes."
        case .chinese: return "Thock 只读取按键事件，绝不会记录、存储或传输你的按键内容。"
        case .japanese: return "Thock はキーイベントのみを読み取ります。キー入力を記録・保存・送信することはありません。"
        case .german: return "Thock liest nur Tastenereignisse. Deine Tastenanschläge werden nie aufgezeichnet, gespeichert oder übertragen."
        case .vietnamese: return "Thock chỉ đọc sự kiện phím. Thock không bao giờ ghi lại, lưu trữ hay truyền đi các lần gõ phím của bạn."
        case .italian: return "Thock legge solo gli eventi della tastiera. Non registra, memorizza né trasmette mai le tue battiture."
        case .portuguese: return "O Thock só lê eventos de teclado. Ele nunca grava, armazena ou transmite o que você digita."
        case .russian: return "Thock считывает только события клавиш. Он никогда не записывает, не хранит и не передаёт ваши нажатия."
        case .polish: return "Thock tylko odczytuje zdarzenia klawiszy. Nigdy nie nagrywa, nie przechowuje ani nie przesyła tego, co piszesz."
        }
    }

    static var onboardingOpenSystemSettings: String {
        switch lang {
        case .english: return "Open System Settings"
        case .spanish: return "Abre Ajustes del Sistema"
        case .french: return "Ouvrez Réglages Système"
        case .chinese: return "打开系统设置"
        case .japanese: return "システム設定を開く"
        case .german: return "Systemeinstellungen öffnen"
        case .vietnamese: return "Mở Cài đặt hệ thống"
        case .italian: return "Apri Impostazioni di Sistema"
        case .portuguese: return "Abra os Ajustes do Sistema"
        case .russian: return "Откройте Системные настройки"
        case .polish: return "Otwórz Ustawienia systemowe"
        }
    }

    static var onboardingAccessPath: String {
        switch lang {
        case .english: return "Privacy & Security › Input Monitoring"
        case .spanish: return "Privacidad y seguridad › Monitorización de entrada"
        case .french: return "Confidentialité et sécurité › Surveillance de l'entrée"
        case .chinese: return "隐私与安全性 › 输入监控"
        case .japanese: return "プライバシーとセキュリティ › 入力監視"
        case .german: return "Datenschutz & Sicherheit › Eingabeüberwachung"
        case .vietnamese: return "Quyền riêng tư & Bảo mật › Giám sát đầu vào"
        case .italian: return "Privacy e sicurezza › Monitoraggio dell'input"
        case .portuguese: return "Privacidade e Segurança › Monitoramento de Entrada"
        case .russian: return "Конфиденциальность и безопасность › Мониторинг ввода"
        case .polish: return "Prywatność i ochrona › Monitorowanie wprowadzania"
        }
    }

    static var onboardingTurnOnThock: String {
        switch lang {
        case .english: return "Turn on Thock"
        case .spanish: return "Activa Thock"
        case .french: return "Activez Thock"
        case .chinese: return "打开 Thock"
        case .japanese: return "Thock をオンにする"
        case .german: return "Thock einschalten"
        case .vietnamese: return "Bật Thock"
        case .italian: return "Attiva Thock"
        case .portuguese: return "Ative o Thock"
        case .russian: return "Включите Thock"
        case .polish: return "Włącz Thock"
        }
    }

    static var onboardingFlipSwitch: String {
        switch lang {
        case .english: return "Flip the switch next to Thock"
        case .spanish: return "Activa el interruptor junto a Thock"
        case .french: return "Activez l'interrupteur à côté de Thock"
        case .chinese: return "打开 Thock 旁边的开关"
        case .japanese: return "Thock の横のスイッチをオンにします"
        case .german: return "Den Schalter neben Thock aktivieren"
        case .vietnamese: return "Bật công tắc bên cạnh Thock"
        case .italian: return "Attiva l'interruttore accanto a Thock"
        case .portuguese: return "Ative a chave ao lado do Thock"
        case .russian: return "Включите переключатель рядом с Thock"
        case .polish: return "Przestaw przełącznik obok Thock"
        }
    }

    static var onboardingHearEverywhere: String {
        switch lang {
        case .english: return "Hear it everywhere"
        case .spanish: return "Escúchalo en todas partes"
        case .french: return "Entendez-le partout"
        case .chinese: return "处处可听"
        case .japanese: return "どこでも鳴らす"
        case .german: return "Überall hören"
        case .vietnamese: return "Nghe ở mọi nơi"
        case .italian: return "Ascoltalo ovunque"
        case .portuguese: return "Ouça em todo lugar"
        case .russian: return "Слышно везде"
        case .polish: return "Słychać go wszędzie"
        }
    }

    static var onboardingStepCompleted: String {
        switch lang {
        case .english: return "Done"
        case .spanish: return "Hecho"
        case .french: return "Terminé"
        case .chinese: return "已完成"
        case .japanese: return "完了"
        case .german: return "Erledigt"
        case .vietnamese: return "Đã xong"
        case .italian: return "Fatto"
        case .portuguese: return "Concluído"
        case .russian: return "Готово"
        case .polish: return "Gotowe"
        }
    }

    static var onboardingStepNotCompleted: String {
        switch lang {
        case .english: return "Not done"
        case .spanish: return "Pendiente"
        case .french: return "Non terminé"
        case .chinese: return "未完成"
        case .japanese: return "未完了"
        case .german: return "Offen"
        case .vietnamese: return "Chưa xong"
        case .italian: return "Da fare"
        case .portuguese: return "Pendente"
        case .russian: return "Не выполнено"
        case .polish: return "Do zrobienia"
        }
    }

    static var onboardingDoneTitle: String {
        switch lang {
        case .english: return "You’re all set"
        case .spanish: return "Todo listo"
        case .french: return "Tout est prêt"
        case .chinese: return "一切就绪"
        case .japanese: return "準備完了"
        case .german: return "Alles bereit"
        case .vietnamese: return "Đã sẵn sàng"
        case .italian: return "Tutto pronto"
        case .portuguese: return "Tudo pronto"
        case .russian: return "Всё готово"
        case .polish: return "Wszystko gotowe"
        }
    }

    static var onboardingDoneBody: String {
        switch lang {
        case .english: return "Thock lives in your menu bar. Here’s how to reach it."
        case .spanish: return "Thock vive en tu barra de menús. Así puedes acceder a él."
        case .french: return "Thock se trouve dans votre barre des menus. Voici comment y accéder."
        case .chinese: return "Thock 位于菜单栏中。以下是使用方法。"
        case .japanese: return "Thock はメニューバーにあります。使い方はこちら。"
        case .german: return "Thock wohnt in deiner Menüleiste. So erreichst du es."
        case .vietnamese: return "Thock nằm trên thanh menu. Đây là cách truy cập."
        case .italian: return "Thock si trova nella barra dei menu. Ecco come raggiungerlo."
        case .portuguese: return "O Thock fica na sua barra de menus. Veja como acessá-lo."
        case .russian: return "Thock находится в строке меню. Вот как им пользоваться."
        case .polish: return "Thock działa na pasku menu. Oto jak do niego dotrzeć."
        }
    }

    static var onboardingOpenThock: String {
        switch lang {
        case .english: return "Open Thock"
        case .spanish: return "Abrir Thock"
        case .french: return "Ouvrir Thock"
        case .chinese: return "打开 Thock"
        case .japanese: return "Thock を開く"
        case .german: return "Thock öffnen"
        case .vietnamese: return "Mở Thock"
        case .italian: return "Apri Thock"
        case .portuguese: return "Abrir o Thock"
        case .russian: return "Открыть Thock"
        case .polish: return "Otwórz Thock"
        }
    }

    static var onboardingClick: String {
        switch lang {
        case .english: return "Click"
        case .spanish: return "Clic"
        case .french: return "Clic"
        case .chinese: return "点按"
        case .japanese: return "クリック"
        case .german: return "Klicken"
        case .vietnamese: return "Nhấp"
        case .italian: return "Clic"
        case .portuguese: return "Clique"
        case .russian: return "Щелчок"
        case .polish: return "Kliknięcie"
        }
    }

    static var onboardingMuteOrUnmute: String {
        switch lang {
        case .english: return "Mute or unmute"
        case .spanish: return "Silenciar o activar sonido"
        case .french: return "Couper ou rétablir le son"
        case .chinese: return "静音或取消静音"
        case .japanese: return "消音／消音解除"
        case .german: return "Stumm schalten oder aufheben"
        case .vietnamese: return "Tắt hoặc bật tiếng"
        case .italian: return "Disattiva o riattiva l'audio"
        case .portuguese: return "Silenciar ou reativar o som"
        case .russian: return "Выключить или включить звук"
        case .polish: return "Wycisz lub przywróć dźwięk"
        }
    }

    static var onboardingRightClick: String {
        switch lang {
        case .english: return "Right-click"
        case .spanish: return "Clic derecho"
        case .french: return "Clic droit"
        case .chinese: return "右键点按"
        case .japanese: return "右クリック"
        case .german: return "Rechtsklick"
        case .vietnamese: return "Nhấp chuột phải"
        case .italian: return "Clic destro"
        case .portuguese: return "Clique com o botão direito"
        case .russian: return "Правый щелчок"
        case .polish: return "Kliknięcie prawym przyciskiem"
        }
    }

    static var onboardingSetShortcut: String {
        switch lang {
        case .english: return "Set Shortcut…"
        case .spanish: return "Asignar atajo…"
        case .french: return "Définir un raccourci…"
        case .chinese: return "设置快捷键…"
        case .japanese: return "ショートカットを設定…"
        case .german: return "Kurzbefehl festlegen…"
        case .vietnamese: return "Đặt phím tắt…"
        case .italian: return "Imposta scorciatoia…"
        case .portuguese: return "Definir atalho…"
        case .russian: return "Задать сочетание…"
        case .polish: return "Ustaw skrót…"
        }
    }

    static var onboardingBack: String {
        switch lang {
        case .english: return "Back"
        case .spanish: return "Atrás"
        case .french: return "Retour"
        case .chinese: return "返回"
        case .japanese: return "戻る"
        case .german: return "Zurück"
        case .vietnamese: return "Quay lại"
        case .italian: return "Indietro"
        case .portuguese: return "Voltar"
        case .russian: return "Назад"
        case .polish: return "Wstecz"
        }
    }

    static var onboardingContinue: String {
        switch lang {
        case .english: return "Continue"
        case .spanish: return "Continuar"
        case .french: return "Continuer"
        case .chinese: return "继续"
        case .japanese: return "続ける"
        case .german: return "Weiter"
        case .vietnamese: return "Tiếp tục"
        case .italian: return "Continua"
        case .portuguese: return "Continuar"
        case .russian: return "Продолжить"
        case .polish: return "Dalej"
        }
    }

    static var onboardingDone: String {
        switch lang {
        case .english: return "Done"
        case .spanish: return "Listo"
        case .french: return "Terminé"
        case .chinese: return "完成"
        case .japanese: return "完了"
        case .german: return "Fertig"
        case .vietnamese: return "Xong"
        case .italian: return "Fine"
        case .portuguese: return "Concluir"
        case .russian: return "Готово"
        case .polish: return "Gotowe"
        }
    }

    static var onboardingSkipForNow: String {
        switch lang {
        case .english: return "Skip for Now"
        case .spanish: return "Omitir por ahora"
        case .french: return "Ignorer pour l'instant"
        case .chinese: return "暂时跳过"
        case .japanese: return "今はスキップ"
        case .german: return "Vorerst überspringen"
        case .vietnamese: return "Bỏ qua lúc này"
        case .italian: return "Salta per ora"
        case .portuguese: return "Pular por enquanto"
        case .russian: return "Пропустить"
        case .polish: return "Pomiń na razie"
        }
    }

    static var onboardingOpenSettings: String {
        switch lang {
        case .english: return "Open Settings"
        case .spanish: return "Abrir Ajustes"
        case .french: return "Ouvrir les Réglages"
        case .chinese: return "打开设置"
        case .japanese: return "設定を開く"
        case .german: return "Einstellungen öffnen"
        case .vietnamese: return "Mở Cài đặt"
        case .italian: return "Apri Impostazioni"
        case .portuguese: return "Abrir Ajustes"
        case .russian: return "Открыть настройки"
        case .polish: return "Otwórz ustawienia"
        }
    }

    static var onboardingAccessNeedsRelaunch: String {
        switch lang {
        case .english: return "Access is on, but macOS hasn't applied it to Thock yet. Quit and reopen Thock, or remove Thock from Input Monitoring and add it again."
        case .spanish: return "El acceso está activado, pero macOS aún no lo ha aplicado a Thock. Cierra y vuelve a abrir Thock, o quita Thock de Monitorización de entrada y vuelve a añadirlo."
        case .french: return "L'accès est activé, mais macOS ne l'a pas encore appliqué à Thock. Quittez puis rouvrez Thock, ou retirez Thock de Surveillance de l'entrée et ajoutez-le à nouveau."
        case .chinese: return "访问权限已开启，但 macOS 尚未将其应用到 Thock。请退出并重新打开 Thock，或在“输入监控”中移除 Thock 后重新添加。"
        case .japanese: return "アクセスはオンですが、macOS がまだ Thock に適用していません。Thock を終了して開き直すか、「入力監視」から Thock を削除して追加し直してください。"
        case .german: return "Der Zugriff ist aktiviert, aber macOS hat ihn noch nicht auf Thock angewendet. Beende Thock und öffne es erneut, oder entferne Thock aus „Eingabeüberwachung“ und füge es wieder hinzu."
        case .vietnamese: return "Quyền truy cập đã bật, nhưng macOS chưa áp dụng cho Thock. Hãy thoát và mở lại Thock, hoặc xóa Thock khỏi Giám sát đầu vào rồi thêm lại."
        case .italian: return "L'accesso è attivo, ma macOS non l'ha ancora applicato a Thock. Esci e riapri Thock, oppure rimuovi Thock da Monitoraggio input e aggiungilo di nuovo."
        case .portuguese: return "O acesso está ativado, mas o macOS ainda não o aplicou ao Thock. Encerre e reabra o Thock, ou remova o Thock de Monitoramento de Entrada e adicione-o novamente."
        case .russian: return "Доступ включён, но macOS ещё не применила его к Thock. Закройте и снова откройте Thock или удалите Thock из «Мониторинга ввода» и добавьте снова."
        case .polish: return "Dostęp jest włączony, ale macOS jeszcze nie zastosował go do Thock. Zamknij i ponownie otwórz Thock albo usuń Thock z Monitorowania wprowadzania i dodaj go ponownie."
        }
    }

    static func onboardingStep(_ current: Int, of total: Int) -> String {
        let format: String
        switch lang {
        case .english: format = "Step %d of %d"
        case .spanish: format = "Paso %d de %d"
        case .french: format = "Étape %d sur %d"
        case .chinese: format = "第 %d 步，共 %d 步"
        case .japanese: format = "ステップ %d / %d"
        case .german: format = "Schritt %d von %d"
        case .vietnamese: format = "Bước %d / %d"
        case .italian: format = "Passo %d di %d"
        case .portuguese: format = "Etapa %d de %d"
        case .russian: format = "Шаг %d из %d"
        case .polish: format = "Krok %d z %d"
        }
        return String(format: format, current, total)
    }

    // MARK: - App Filter

    static var apps: String {
        switch lang {
        case .english: return "Apps"
        case .spanish: return "Apps"
        case .french: return "Applications"
        case .chinese: return "应用"
        case .japanese: return "アプリ"
        case .german: return "Apps"
        case .vietnamese: return "Ứng dụng"
        case .italian: return "App"
        case .portuguese: return "Apps"
        case .russian: return "Приложения"
        case .polish: return "Aplikacje"
        }
    }

    static var appFilterSection: String {
        switch lang {
        case .english: return "Sounds per App"
        case .spanish: return "Sonido por app"
        case .french: return "Sons par application"
        case .chinese: return "按应用播放声音"
        case .japanese: return "アプリごとのサウンド"
        case .german: return "Töne pro App"
        case .vietnamese: return "Âm thanh theo ứng dụng"
        case .italian: return "Suoni per app"
        case .portuguese: return "Sons por app"
        case .russian: return "Звуки по приложениям"
        case .polish: return "Dźwięki w aplikacjach"
        }
    }

    static var appFilterPlaySounds: String {
        switch lang {
        case .english: return "Play sounds"
        case .spanish: return "Reproducir sonidos"
        case .french: return "Jouer les sons"
        case .chinese: return "播放声音"
        case .japanese: return "サウンドを再生"
        case .german: return "Töne abspielen"
        case .vietnamese: return "Phát âm thanh"
        case .italian: return "Riproduci suoni"
        case .portuguese: return "Reproduzir sons"
        case .russian: return "Воспроизводить звуки"
        case .polish: return "Odtwarzaj dźwięki"
        }
    }

    static var appFilterPlaySoundsSubtitle: String {
        switch lang {
        case .english: return "Key and mouse sounds follow the app in front."
        case .spanish: return "Los sonidos de teclas y ratón siguen a la app en primer plano."
        case .french: return "Les sons du clavier et de la souris suivent l'application au premier plan."
        case .chinese: return "按键和鼠标声音取决于前台应用。"
        case .japanese: return "キーとマウスのサウンドは最前面のアプリに従います。"
        case .german: return "Tasten- und Maustöne richten sich nach der App im Vordergrund."
        case .vietnamese: return "Âm thanh phím và chuột tuân theo ứng dụng đang ở phía trước."
        case .italian: return "I suoni di tasti e mouse seguono l'app in primo piano."
        case .portuguese: return "Os sons de teclas e rato seguem a app em primeiro plano."
        case .russian: return "Звуки клавиш и мыши зависят от активного приложения."
        case .polish: return "Dźwięki klawiszy i myszy zależą od aplikacji na pierwszym planie."
        }
    }

    static var appFilterEverywhere: String {
        switch lang {
        case .english: return "In all apps"
        case .spanish: return "En todas las apps"
        case .french: return "Dans toutes les applications"
        case .chinese: return "在所有应用中"
        case .japanese: return "すべてのアプリで"
        case .german: return "In allen Apps"
        case .vietnamese: return "Trong mọi ứng dụng"
        case .italian: return "In tutte le app"
        case .portuguese: return "Em todas as apps"
        case .russian: return "Во всех приложениях"
        case .polish: return "We wszystkich aplikacjach"
        }
    }

    static var appFilterExceptChosen: String {
        switch lang {
        case .english: return "In all apps except these"
        case .spanish: return "En todas las apps excepto estas"
        case .french: return "Partout sauf dans ces applications"
        case .chinese: return "除这些应用外的所有应用"
        case .japanese: return "これらのアプリ以外すべて"
        case .german: return "In allen Apps außer diesen"
        case .vietnamese: return "Mọi ứng dụng trừ những ứng dụng này"
        case .italian: return "In tutte le app tranne queste"
        case .portuguese: return "Em todas as apps exceto estas"
        case .russian: return "Во всех, кроме этих"
        case .polish: return "We wszystkich oprócz tych"
        }
    }

    static var appFilterOnlyChosen: String {
        switch lang {
        case .english: return "Only in these apps"
        case .spanish: return "Solo en estas apps"
        case .french: return "Uniquement dans ces applications"
        case .chinese: return "仅在这些应用中"
        case .japanese: return "これらのアプリのみ"
        case .german: return "Nur in diesen Apps"
        case .vietnamese: return "Chỉ trong những ứng dụng này"
        case .italian: return "Solo in queste app"
        case .portuguese: return "Apenas nestas apps"
        case .russian: return "Только в этих приложениях"
        case .polish: return "Tylko w tych aplikacjach"
        }
    }

    static var appFilterChosenApps: String {
        switch lang {
        case .english: return "Chosen Apps"
        case .spanish: return "Apps elegidas"
        case .french: return "Applications choisies"
        case .chinese: return "已选应用"
        case .japanese: return "選択したアプリ"
        case .german: return "Ausgewählte Apps"
        case .vietnamese: return "Ứng dụng đã chọn"
        case .italian: return "App scelte"
        case .portuguese: return "Apps escolhidas"
        case .russian: return "Выбранные приложения"
        case .polish: return "Wybrane aplikacje"
        }
    }

    static var appFilterEmpty: String {
        switch lang {
        case .english: return "No apps chosen yet. Until you add one, sounds play in all apps."
        case .spanish: return "Aún no hay apps elegidas. Hasta que añadas una, los sonidos suenan en todas."
        case .french: return "Aucune application choisie. Tant que vous n'en ajoutez pas, les sons sont joués partout."
        case .chinese: return "尚未选择应用。添加应用之前，所有应用中都会播放声音。"
        case .japanese: return "アプリがまだ選択されていません。追加するまで、すべてのアプリでサウンドが鳴ります。"
        case .german: return "Noch keine Apps ausgewählt. Bis du eine hinzufügst, sind Töne in allen Apps aktiv."
        case .vietnamese: return "Chưa chọn ứng dụng nào. Cho đến khi bạn thêm, âm thanh sẽ phát trong mọi ứng dụng."
        case .italian: return "Nessuna app scelta. Finché non ne aggiungi una, i suoni sono attivi in tutte le app."
        case .portuguese: return "Nenhuma app escolhida. Até adicionar uma, os sons tocam em todas as apps."
        case .russian: return "Приложения ещё не выбраны. Пока вы не добавите хотя бы одно, звуки играют везде."
        case .polish: return "Nie wybrano jeszcze aplikacji. Dopóki jakiejś nie dodasz, dźwięki grają wszędzie."
        }
    }

    static var appFilterAddRunning: String {
        switch lang {
        case .english: return "Add Running App"
        case .spanish: return "Añadir app abierta"
        case .french: return "Ajouter une app ouverte"
        case .chinese: return "添加正在运行的应用"
        case .japanese: return "起動中のアプリを追加"
        case .german: return "Laufende App hinzufügen"
        case .vietnamese: return "Thêm ứng dụng đang chạy"
        case .italian: return "Aggiungi app aperta"
        case .portuguese: return "Adicionar app aberta"
        case .russian: return "Добавить запущенное"
        case .polish: return "Dodaj uruchomioną"
        }
    }

    static var appFilterNoRunningApps: String {
        switch lang {
        case .english: return "No other apps are running"
        case .spanish: return "No hay otras apps abiertas"
        case .french: return "Aucune autre application ouverte"
        case .chinese: return "没有其他正在运行的应用"
        case .japanese: return "他に起動中のアプリはありません"
        case .german: return "Keine anderen Apps laufen"
        case .vietnamese: return "Không có ứng dụng nào khác đang chạy"
        case .italian: return "Nessun'altra app aperta"
        case .portuguese: return "Nenhuma outra app aberta"
        case .russian: return "Других запущенных приложений нет"
        case .polish: return "Brak innych uruchomionych aplikacji"
        }
    }

    static var appFilterChooseFile: String {
        switch lang {
        case .english: return "Choose App…"
        case .spanish: return "Elegir app…"
        case .french: return "Choisir une app…"
        case .chinese: return "选择应用…"
        case .japanese: return "アプリを選択…"
        case .german: return "App auswählen…"
        case .vietnamese: return "Chọn ứng dụng…"
        case .italian: return "Scegli app…"
        case .portuguese: return "Escolher app…"
        case .russian: return "Выбрать приложение…"
        case .polish: return "Wybierz aplikację…"
        }
    }

    static var appFilterRemove: String {
        switch lang {
        case .english: return "Remove"
        case .spanish: return "Quitar"
        case .french: return "Retirer"
        case .chinese: return "移除"
        case .japanese: return "削除"
        case .german: return "Entfernen"
        case .vietnamese: return "Xóa"
        case .italian: return "Rimuovi"
        case .portuguese: return "Remover"
        case .russian: return "Удалить"
        case .polish: return "Usuń"
        }
    }

    // MARK: - Soundpack Library

    static var soundpackLibrary: String {
        switch lang {
        case .english: return "Library"
        case .spanish: return "Biblioteca"
        case .french: return "Bibliothèque"
        case .chinese: return "资源库"
        case .japanese: return "ライブラリ"
        case .german: return "Bibliothek"
        case .vietnamese: return "Thư viện"
        case .italian: return "Libreria"
        case .portuguese: return "Biblioteca"
        case .russian: return "Библиотека"
        case .polish: return "Biblioteka"
        }
    }

    static var soundpackGetMore: String {
        switch lang {
        case .english: return "Get more"
        case .spanish: return "Conseguir más"
        case .french: return "Obtenir plus"
        case .chinese: return "获取更多"
        case .japanese: return "さらに入手"
        case .german: return "Mehr laden"
        case .vietnamese: return "Tải thêm"
        case .italian: return "Scarica altri"
        case .portuguese: return "Obter mais"
        case .russian: return "Загрузить ещё"
        case .polish: return "Pobierz więcej"
        }
    }

    static var soundpackSearch: String {
        switch lang {
        case .english: return "Search soundpacks"
        case .spanish: return "Buscar paquetes de sonido"
        case .french: return "Rechercher des packs de sons"
        case .chinese: return "搜索音效包"
        case .japanese: return "サウンドパックを検索"
        case .german: return "Soundpakete durchsuchen"
        case .vietnamese: return "Tìm gói âm thanh"
        case .italian: return "Cerca pacchetti audio"
        case .portuguese: return "Pesquisar pacotes de som"
        case .russian: return "Поиск звуковых наборов"
        case .polish: return "Szukaj pakietów dźwięków"
        }
    }

    static var soundpackClearSearch: String {
        switch lang {
        case .english: return "Clear search"
        case .spanish: return "Borrar búsqueda"
        case .french: return "Effacer la recherche"
        case .chinese: return "清除搜索"
        case .japanese: return "検索をクリア"
        case .german: return "Suche löschen"
        case .vietnamese: return "Xóa tìm kiếm"
        case .italian: return "Cancella ricerca"
        case .portuguese: return "Limpar pesquisa"
        case .russian: return "Очистить поиск"
        case .polish: return "Wyczyść wyszukiwanie"
        }
    }

    static var soundpackFilter: String {
        switch lang {
        case .english: return "Filter"
        case .spanish: return "Filtrar"
        case .french: return "Filtrer"
        case .chinese: return "筛选"
        case .japanese: return "フィルタ"
        case .german: return "Filtern"
        case .vietnamese: return "Lọc"
        case .italian: return "Filtra"
        case .portuguese: return "Filtrar"
        case .russian: return "Фильтр"
        case .polish: return "Filtruj"
        }
    }

    static var soundpackFilterAll: String {
        switch lang {
        case .english: return "All"
        case .spanish: return "Todos"
        case .french: return "Tous"
        case .chinese: return "全部"
        case .japanese: return "すべて"
        case .german: return "Alle"
        case .vietnamese: return "Tất cả"
        case .italian: return "Tutti"
        case .portuguese: return "Todos"
        case .russian: return "Все"
        case .polish: return "Wszystkie"
        }
    }

    static var soundpackFilterFavorites: String {
        switch lang {
        case .english: return "Favourites"
        case .spanish: return "Favoritos"
        case .french: return "Favoris"
        case .chinese: return "收藏"
        case .japanese: return "お気に入り"
        case .german: return "Favoriten"
        case .vietnamese: return "Yêu thích"
        case .italian: return "Preferiti"
        case .portuguese: return "Favoritos"
        case .russian: return "Избранное"
        case .polish: return "Ulubione"
        }
    }

    static var soundpackFilterRegistry: String {
        switch lang {
        case .english: return "Registry"
        case .spanish: return "Catálogo"
        case .french: return "Catalogue"
        case .chinese: return "官方目录"
        case .japanese: return "カタログ"
        case .german: return "Katalog"
        case .vietnamese: return "Danh mục"
        case .italian: return "Catalogo"
        case .portuguese: return "Catálogo"
        case .russian: return "Каталог"
        case .polish: return "Katalog"
        }
    }

    static var soundpackFilterImported: String {
        switch lang {
        case .english: return "Imported"
        case .spanish: return "Importados"
        case .french: return "Importés"
        case .chinese: return "已导入"
        case .japanese: return "読み込み済み"
        case .german: return "Importiert"
        case .vietnamese: return "Đã nhập"
        case .italian: return "Importati"
        case .portuguese: return "Importados"
        case .russian: return "Импортированные"
        case .polish: return "Zaimportowane"
        }
    }

    static var soundpackFilterFolder: String {
        switch lang {
        case .english: return "Folder"
        case .spanish: return "Carpeta"
        case .french: return "Dossier"
        case .chinese: return "文件夹"
        case .japanese: return "フォルダ"
        case .german: return "Ordner"
        case .vietnamese: return "Thư mục"
        case .italian: return "Cartella"
        case .portuguese: return "Pasta"
        case .russian: return "Папка"
        case .polish: return "Folder"
        }
    }

    static var soundpackFilterHidden: String {
        switch lang {
        case .english: return "Hidden"
        case .spanish: return "Ocultos"
        case .french: return "Masqués"
        case .chinese: return "已隐藏"
        case .japanese: return "非表示"
        case .german: return "Ausgeblendet"
        case .vietnamese: return "Đã ẩn"
        case .italian: return "Nascosti"
        case .portuguese: return "Ocultos"
        case .russian: return "Скрытые"
        case .polish: return "Ukryte"
        }
    }

    static var soundpackSort: String {
        switch lang {
        case .english: return "Sort"
        case .spanish: return "Ordenar"
        case .french: return "Trier"
        case .chinese: return "排序"
        case .japanese: return "並べ替え"
        case .german: return "Sortieren"
        case .vietnamese: return "Sắp xếp"
        case .italian: return "Ordina"
        case .portuguese: return "Ordenar"
        case .russian: return "Сортировка"
        case .polish: return "Sortuj"
        }
    }

    static var soundpackSortName: String {
        switch lang {
        case .english: return "Name"
        case .spanish: return "Nombre"
        case .french: return "Nom"
        case .chinese: return "名称"
        case .japanese: return "名前"
        case .german: return "Name"
        case .vietnamese: return "Tên"
        case .italian: return "Nome"
        case .portuguese: return "Nome"
        case .russian: return "Название"
        case .polish: return "Nazwa"
        }
    }

    static var soundpackSortRecent: String {
        switch lang {
        case .english: return "Recently used"
        case .spanish: return "Usados recientemente"
        case .french: return "Utilisés récemment"
        case .chinese: return "最近使用"
        case .japanese: return "最近使った項目"
        case .german: return "Zuletzt verwendet"
        case .vietnamese: return "Dùng gần đây"
        case .italian: return "Usati di recente"
        case .portuguese: return "Usados recentemente"
        case .russian: return "Недавно использованные"
        case .polish: return "Ostatnio używane"
        }
    }

    static var soundpackSortBrand: String {
        switch lang {
        case .english: return "Brand"
        case .spanish: return "Marca"
        case .french: return "Marque"
        case .chinese: return "品牌"
        case .japanese: return "ブランド"
        case .german: return "Marke"
        case .vietnamese: return "Thương hiệu"
        case .italian: return "Marca"
        case .portuguese: return "Marca"
        case .russian: return "Бренд"
        case .polish: return "Marka"
        }
    }

    static var soundpackImportButton: String {
        switch lang {
        case .english: return "Import…"
        case .spanish: return "Importar…"
        case .french: return "Importer…"
        case .chinese: return "导入…"
        case .japanese: return "読み込む…"
        case .german: return "Importieren…"
        case .vietnamese: return "Nhập…"
        case .italian: return "Importa…"
        case .portuguese: return "Importar…"
        case .russian: return "Импорт…"
        case .polish: return "Importuj…"
        }
    }

    static var soundpackImportPrompt: String {
        switch lang {
        case .english: return "Import"
        case .spanish: return "Importar"
        case .french: return "Importer"
        case .chinese: return "导入"
        case .japanese: return "読み込む"
        case .german: return "Importieren"
        case .vietnamese: return "Nhập"
        case .italian: return "Importa"
        case .portuguese: return "Importar"
        case .russian: return "Импортировать"
        case .polish: return "Importuj"
        }
    }

    static var soundpackImportPanelMessage: String {
        switch lang {
        case .english: return "Choose soundpack folders or .zip files from Thock, Mechvibes, WayClick, LeanType or Clackety."
        case .spanish: return "Elige carpetas de paquetes de sonido o archivos .zip de Thock, Mechvibes, WayClick, LeanType o Clackety."
        case .french: return "Choisissez des dossiers de packs de sons ou des fichiers .zip de Thock, Mechvibes, WayClick, LeanType ou Clackety."
        case .chinese: return "选择来自 Thock、Mechvibes、WayClick、LeanType 或 Clackety 的音效包文件夹或 .zip 文件。"
        case .japanese: return "Thock、Mechvibes、WayClick、LeanType、Clackety のサウンドパックのフォルダまたは .zip ファイルを選択してください。"
        case .german: return "Wähle Soundpaket-Ordner oder .zip-Dateien von Thock, Mechvibes, WayClick, LeanType oder Clackety."
        case .vietnamese: return "Chọn thư mục gói âm thanh hoặc tệp .zip từ Thock, Mechvibes, WayClick, LeanType hoặc Clackety."
        case .italian: return "Scegli cartelle di pacchetti audio o file .zip di Thock, Mechvibes, WayClick, LeanType o Clackety."
        case .portuguese: return "Escolha pastas de pacotes de som ou arquivos .zip do Thock, Mechvibes, WayClick, LeanType ou Clackety."
        case .russian: return "Выберите папки звуковых наборов или файлы .zip из Thock, Mechvibes, WayClick, LeanType или Clackety."
        case .polish: return "Wybierz foldery pakietów dźwięków lub pliki .zip z Thock, Mechvibes, WayClick, LeanType lub Clackety."
        }
    }

    static var soundpackDropHint: String {
        switch lang {
        case .english: return "Drop soundpack folders or .zip files here to import them."
        case .spanish: return "Suelta aquí carpetas de paquetes de sonido o archivos .zip para importarlos."
        case .french: return "Déposez ici des dossiers de packs de sons ou des fichiers .zip pour les importer."
        case .chinese: return "将音效包文件夹或 .zip 文件拖到此处即可导入。"
        case .japanese: return "サウンドパックのフォルダや .zip ファイルをここにドロップして読み込みます。"
        case .german: return "Soundpaket-Ordner oder .zip-Dateien hierher ziehen, um sie zu importieren."
        case .vietnamese: return "Thả thư mục gói âm thanh hoặc tệp .zip vào đây để nhập."
        case .italian: return "Trascina qui cartelle di pacchetti audio o file .zip per importarli."
        case .portuguese: return "Solte aqui pastas de pacotes de som ou arquivos .zip para importá-los."
        case .russian: return "Перетащите сюда папки звуковых наборов или файлы .zip, чтобы импортировать их."
        case .polish: return "Upuść tutaj foldery pakietów dźwięków lub pliki .zip, aby je zaimportować."
        }
    }

    static func soundpackImporting(_ completed: Int, of total: Int) -> String {
        switch lang {
        case .english: return "Importing \(completed) of \(total)…"
        case .spanish: return "Importando \(completed) de \(total)…"
        case .french: return "Importation \(completed) sur \(total)…"
        case .chinese: return "正在导入第 \(completed) 个，共 \(total) 个…"
        case .japanese: return "読み込み中 \(completed)/\(total)…"
        case .german: return "Importiere \(completed) von \(total)…"
        case .vietnamese: return "Đang nhập \(completed)/\(total)…"
        case .italian: return "Importazione \(completed) di \(total)…"
        case .portuguese: return "Importando \(completed) de \(total)…"
        case .russian: return "Импорт \(completed) из \(total)…"
        case .polish: return "Importowanie \(completed) z \(total)…"
        }
    }

    static var soundpackImportSummaryDuplicates: String {
        switch lang {
        case .english: return "Already in your library"
        case .spanish: return "Ya están en tu biblioteca"
        case .french: return "Déjà dans votre bibliothèque"
        case .chinese: return "已在资源库中"
        case .japanese: return "すでにライブラリにあります"
        case .german: return "Bereits in deiner Bibliothek"
        case .vietnamese: return "Đã có trong thư viện"
        case .italian: return "Già nella tua libreria"
        case .portuguese: return "Já estão na sua biblioteca"
        case .russian: return "Уже есть в библиотеке"
        case .polish: return "Już w Twojej bibliotece"
        }
    }

    static func soundpackDuplicateOf(_ file: String, existing: String) -> String {
        switch lang {
        case .english: return "\(file) sounds like \(existing)"
        case .spanish: return "\(file) suena como \(existing)"
        case .french: return "\(file) sonne comme \(existing)"
        case .chinese: return "\(file) 听起来与 \(existing) 相同"
        case .japanese: return "\(file) は \(existing) と同じ音です"
        case .german: return "\(file) klingt wie \(existing)"
        case .vietnamese: return "\(file) nghe giống \(existing)"
        case .italian: return "\(file) suona come \(existing)"
        case .portuguese: return "\(file) soa como \(existing)"
        case .russian: return "\(file) звучит как \(existing)"
        case .polish: return "\(file) brzmi jak \(existing)"
        }
    }

    static var soundpackImportAnyway: String {
        switch lang {
        case .english: return "Import anyway"
        case .spanish: return "Importar de todos modos"
        case .french: return "Importer quand même"
        case .chinese: return "仍然导入"
        case .japanese: return "それでも読み込む"
        case .german: return "Trotzdem importieren"
        case .vietnamese: return "Vẫn nhập"
        case .italian: return "Importa comunque"
        case .portuguese: return "Importar mesmo assim"
        case .russian: return "Всё равно импортировать"
        case .polish: return "Importuj mimo to"
        }
    }

    static var soundpackImportSummaryFailed: String {
        switch lang {
        case .english: return "Couldn't import"
        case .spanish: return "No se pudieron importar"
        case .french: return "Échec de l'importation"
        case .chinese: return "无法导入"
        case .japanese: return "読み込めませんでした"
        case .german: return "Import fehlgeschlagen"
        case .vietnamese: return "Không thể nhập"
        case .italian: return "Importazione non riuscita"
        case .portuguese: return "Não foi possível importar"
        case .russian: return "Не удалось импортировать"
        case .polish: return "Nie udało się zaimportować"
        }
    }

    static func soundpackImportUnsupported(_ file: String) -> String {
        switch lang {
        case .english: return "\(file) isn't a folder or .zip file"
        case .spanish: return "\(file) no es una carpeta ni un archivo .zip"
        case .french: return "\(file) n'est ni un dossier ni un fichier .zip"
        case .chinese: return "\(file) 不是文件夹或 .zip 文件"
        case .japanese: return "\(file) はフォルダでも .zip ファイルでもありません"
        case .german: return "\(file) ist kein Ordner und keine .zip-Datei"
        case .vietnamese: return "\(file) không phải thư mục hoặc tệp .zip"
        case .italian: return "\(file) non è una cartella né un file .zip"
        case .portuguese: return "\(file) não é uma pasta nem um arquivo .zip"
        case .russian: return "\(file) — не папка и не файл .zip"
        case .polish: return "\(file) nie jest folderem ani plikiem .zip"
        }
    }

    static var soundpackImportSummarySkipped: String {
        switch lang {
        case .english: return "Skipped files"
        case .spanish: return "Archivos omitidos"
        case .french: return "Fichiers ignorés"
        case .chinese: return "已跳过的文件"
        case .japanese: return "スキップしたファイル"
        case .german: return "Übersprungene Dateien"
        case .vietnamese: return "Tệp bị bỏ qua"
        case .italian: return "File saltati"
        case .portuguese: return "Arquivos ignorados"
        case .russian: return "Пропущенные файлы"
        case .polish: return "Pominięte pliki"
        }
    }

    static var soundpackSkippedMissing: String {
        switch lang {
        case .english: return "missing"
        case .spanish: return "no encontrado"
        case .french: return "introuvable"
        case .chinese: return "缺失"
        case .japanese: return "見つかりません"
        case .german: return "fehlt"
        case .vietnamese: return "bị thiếu"
        case .italian: return "mancante"
        case .portuguese: return "ausente"
        case .russian: return "отсутствует"
        case .polish: return "brak pliku"
        }
    }

    static var soundpackSkippedUndecodable: String {
        switch lang {
        case .english: return "can't be decoded"
        case .spanish: return "no se puede decodificar"
        case .french: return "illisible"
        case .chinese: return "无法解码"
        case .japanese: return "デコードできません"
        case .german: return "nicht dekodierbar"
        case .vietnamese: return "không giải mã được"
        case .italian: return "non decodificabile"
        case .portuguese: return "não pode ser decodificado"
        case .russian: return "не удалось декодировать"
        case .polish: return "nie można zdekodować"
        }
    }

    static var soundpackSkippedUnsafePath: String {
        switch lang {
        case .english: return "outside the pack"
        case .spanish: return "fuera del paquete"
        case .french: return "hors du pack"
        case .chinese: return "位于包外"
        case .japanese: return "パックの外にあります"
        case .german: return "außerhalb des Pakets"
        case .vietnamese: return "nằm ngoài gói"
        case .italian: return "fuori dal pacchetto"
        case .portuguese: return "fora do pacote"
        case .russian: return "вне набора"
        case .polish: return "poza pakietem"
        }
    }

    static var soundpackSkippedSilent: String {
        switch lang {
        case .english: return "silent"
        case .spanish: return "silencioso"
        case .french: return "silencieux"
        case .chinese: return "无声"
        case .japanese: return "無音"
        case .german: return "stumm"
        case .vietnamese: return "không có tiếng"
        case .italian: return "silenzioso"
        case .portuguese: return "silencioso"
        case .russian: return "без звука"
        case .polish: return "cisza"
        }
    }

    static var soundpackSkippedOutOfRange: String {
        switch lang {
        case .english: return "slice out of range"
        case .spanish: return "fragmento fuera de rango"
        case .french: return "extrait hors limites"
        case .chinese: return "片段超出范围"
        case .japanese: return "範囲外の区間"
        case .german: return "Ausschnitt außerhalb des Bereichs"
        case .vietnamese: return "đoạn cắt ngoài phạm vi"
        case .italian: return "segmento fuori intervallo"
        case .portuguese: return "trecho fora do intervalo"
        case .russian: return "фрагмент вне диапазона"
        case .polish: return "fragment poza zakresem"
        }
    }

    static var soundpackDismiss: String {
        switch lang {
        case .english: return "Dismiss"
        case .spanish: return "Cerrar"
        case .french: return "Fermer"
        case .chinese: return "关闭"
        case .japanese: return "閉じる"
        case .german: return "Schließen"
        case .vietnamese: return "Đóng"
        case .italian: return "Chiudi"
        case .portuguese: return "Fechar"
        case .russian: return "Закрыть"
        case .polish: return "Zamknij"
        }
    }

    static var soundpackUse: String {
        switch lang {
        case .english: return "Use"
        case .spanish: return "Usar"
        case .french: return "Utiliser"
        case .chinese: return "使用"
        case .japanese: return "使用"
        case .german: return "Verwenden"
        case .vietnamese: return "Dùng"
        case .italian: return "Usa"
        case .portuguese: return "Usar"
        case .russian: return "Использовать"
        case .polish: return "Użyj"
        }
    }

    static func soundpackUseNamed(_ name: String) -> String {
        switch lang {
        case .english: return "Use \(name)"
        case .spanish: return "Usar \(name)"
        case .french: return "Utiliser \(name)"
        case .chinese: return "使用\(name)"
        case .japanese: return "\(name)を使用"
        case .german: return "\(name) verwenden"
        case .vietnamese: return "Dùng \(name)"
        case .italian: return "Usa \(name)"
        case .portuguese: return "Usar \(name)"
        case .russian: return "Использовать \(name)"
        case .polish: return "Użyj \(name)"
        }
    }

    static func soundpackInUse(_ name: String) -> String {
        switch lang {
        case .english: return "\(name), in use"
        case .spanish: return "\(name), en uso"
        case .french: return "\(name), utilisé"
        case .chinese: return "\(name)，使用中"
        case .japanese: return "\(name)、使用中"
        case .german: return "\(name), in Verwendung"
        case .vietnamese: return "\(name), đang dùng"
        case .italian: return "\(name), in uso"
        case .portuguese: return "\(name), em uso"
        case .russian: return "\(name), используется"
        case .polish: return "\(name), w użyciu"
        }
    }

    static var soundpackPreview: String {
        switch lang {
        case .english: return "Preview"
        case .spanish: return "Escuchar"
        case .french: return "Écouter"
        case .chinese: return "试听"
        case .japanese: return "試聴"
        case .german: return "Anhören"
        case .vietnamese: return "Nghe thử"
        case .italian: return "Ascolta"
        case .portuguese: return "Ouvir"
        case .russian: return "Прослушать"
        case .polish: return "Odsłuchaj"
        }
    }

    static func soundpackPreviewNamed(_ name: String) -> String {
        switch lang {
        case .english: return "Preview \(name)"
        case .spanish: return "Escuchar \(name)"
        case .french: return "Écouter \(name)"
        case .chinese: return "试听\(name)"
        case .japanese: return "\(name)を試聴"
        case .german: return "\(name) anhören"
        case .vietnamese: return "Nghe thử \(name)"
        case .italian: return "Ascolta \(name)"
        case .portuguese: return "Ouvir \(name)"
        case .russian: return "Прослушать \(name)"
        case .polish: return "Odsłuchaj \(name)"
        }
    }

    static var soundpackFavorite: String {
        switch lang {
        case .english: return "Favourite"
        case .spanish: return "Marcar como favorito"
        case .french: return "Ajouter aux favoris"
        case .chinese: return "收藏"
        case .japanese: return "お気に入りに追加"
        case .german: return "Zu Favoriten"
        case .vietnamese: return "Thêm vào yêu thích"
        case .italian: return "Aggiungi ai preferiti"
        case .portuguese: return "Favoritar"
        case .russian: return "В избранное"
        case .polish: return "Dodaj do ulubionych"
        }
    }

    static var soundpackUnfavorite: String {
        switch lang {
        case .english: return "Remove from favourites"
        case .spanish: return "Quitar de favoritos"
        case .french: return "Retirer des favoris"
        case .chinese: return "取消收藏"
        case .japanese: return "お気に入りから削除"
        case .german: return "Aus Favoriten entfernen"
        case .vietnamese: return "Bỏ khỏi yêu thích"
        case .italian: return "Rimuovi dai preferiti"
        case .portuguese: return "Remover dos favoritos"
        case .russian: return "Убрать из избранного"
        case .polish: return "Usuń z ulubionych"
        }
    }

    static var soundpackHide: String {
        switch lang {
        case .english: return "Hide from menu & shortcuts"
        case .spanish: return "Ocultar del menú y los atajos"
        case .french: return "Masquer du menu et des raccourcis"
        case .chinese: return "从菜单和快捷键中隐藏"
        case .japanese: return "メニューとショートカットから隠す"
        case .german: return "In Menü & Kurzbefehlen ausblenden"
        case .vietnamese: return "Ẩn khỏi menu và phím tắt"
        case .italian: return "Nascondi da menu e scorciatoie"
        case .portuguese: return "Ocultar do menu e dos atalhos"
        case .russian: return "Скрыть из меню и сочетаний клавиш"
        case .polish: return "Ukryj w menu i skrótach"
        }
    }

    static var soundpackUnhide: String {
        switch lang {
        case .english: return "Show in menu & shortcuts"
        case .spanish: return "Mostrar en el menú y los atajos"
        case .french: return "Afficher dans le menu et les raccourcis"
        case .chinese: return "在菜单和快捷键中显示"
        case .japanese: return "メニューとショートカットに表示"
        case .german: return "In Menü & Kurzbefehlen zeigen"
        case .vietnamese: return "Hiện trong menu và phím tắt"
        case .italian: return "Mostra in menu e scorciatoie"
        case .portuguese: return "Mostrar no menu e nos atalhos"
        case .russian: return "Показывать в меню и сочетаниях клавиш"
        case .polish: return "Pokaż w menu i skrótach"
        }
    }

    static var soundpackRenameEllipsis: String {
        switch lang {
        case .english: return "Rename…"
        case .spanish: return "Renombrar…"
        case .french: return "Renommer…"
        case .chinese: return "重命名…"
        case .japanese: return "名前を変更…"
        case .german: return "Umbenennen…"
        case .vietnamese: return "Đổi tên…"
        case .italian: return "Rinomina…"
        case .portuguese: return "Renomear…"
        case .russian: return "Переименовать…"
        case .polish: return "Zmień nazwę…"
        }
    }

    static var soundpackRename: String {
        switch lang {
        case .english: return "Rename"
        case .spanish: return "Renombrar"
        case .french: return "Renommer"
        case .chinese: return "重命名"
        case .japanese: return "名前を変更"
        case .german: return "Umbenennen"
        case .vietnamese: return "Đổi tên"
        case .italian: return "Rinomina"
        case .portuguese: return "Renomear"
        case .russian: return "Переименовать"
        case .polish: return "Zmień nazwę"
        }
    }

    static func soundpackRenameMessage(_ original: String) -> String {
        switch lang {
        case .english: return "Leave empty to use its own name, \(original)."
        case .spanish: return "Déjalo vacío para usar su nombre original, \(original)."
        case .french: return "Laissez vide pour utiliser son nom d'origine, \(original)."
        case .chinese: return "留空则使用其原始名称“\(original)”。"
        case .japanese: return "空欄にすると元の名前「\(original)」を使います。"
        case .german: return "Leer lassen, um den eigenen Namen zu verwenden: \(original)."
        case .vietnamese: return "Để trống để dùng tên gốc, \(original)."
        case .italian: return "Lascia vuoto per usare il nome originale, \(original)."
        case .portuguese: return "Deixe vazio para usar o nome original, \(original)."
        case .russian: return "Оставьте пустым, чтобы использовать исходное название — \(original)."
        case .polish: return "Zostaw puste, aby użyć oryginalnej nazwy: \(original)."
        }
    }

    static var soundpackShowInFinder: String {
        switch lang {
        case .english: return "Show in Finder"
        case .spanish: return "Mostrar en Finder"
        case .french: return "Afficher dans le Finder"
        case .chinese: return "在访达中显示"
        case .japanese: return "Finderに表示"
        case .german: return "Im Finder zeigen"
        case .vietnamese: return "Hiện trong Finder"
        case .italian: return "Mostra nel Finder"
        case .portuguese: return "Mostrar no Finder"
        case .russian: return "Показать в Finder"
        case .polish: return "Pokaż w Finderze"
        }
    }

    static var soundpackShowLicense: String {
        switch lang {
        case .english: return "Show licence"
        case .spanish: return "Ver licencia"
        case .french: return "Afficher la licence"
        case .chinese: return "查看许可证"
        case .japanese: return "ライセンスを表示"
        case .german: return "Lizenz anzeigen"
        case .vietnamese: return "Xem giấy phép"
        case .italian: return "Mostra licenza"
        case .portuguese: return "Ver licença"
        case .russian: return "Показать лицензию"
        case .polish: return "Pokaż licencję"
        }
    }

    static func soundpackLicense(_ type: String) -> String {
        switch lang {
        case .english: return "Licence: \(type)"
        case .spanish: return "Licencia: \(type)"
        case .french: return "Licence : \(type)"
        case .chinese: return "许可证：\(type)"
        case .japanese: return "ライセンス：\(type)"
        case .german: return "Lizenz: \(type)"
        case .vietnamese: return "Giấy phép: \(type)"
        case .italian: return "Licenza: \(type)"
        case .portuguese: return "Licença: \(type)"
        case .russian: return "Лицензия: \(type)"
        case .polish: return "Licencja: \(type)"
        }
    }

    static var soundpackLicenseUnknown: String {
        switch lang {
        case .english: return "Unknown"
        case .spanish: return "Desconocida"
        case .french: return "Inconnue"
        case .chinese: return "未知"
        case .japanese: return "不明"
        case .german: return "Unbekannt"
        case .vietnamese: return "Không rõ"
        case .italian: return "Sconosciuta"
        case .portuguese: return "Desconhecida"
        case .russian: return "Неизвестна"
        case .polish: return "Nieznana"
        }
    }

    static var soundpackOpenLicense: String {
        switch lang {
        case .english: return "Open licence"
        case .spanish: return "Abrir licencia"
        case .french: return "Ouvrir la licence"
        case .chinese: return "打开许可证"
        case .japanese: return "ライセンスを開く"
        case .german: return "Lizenz öffnen"
        case .vietnamese: return "Mở giấy phép"
        case .italian: return "Apri licenza"
        case .portuguese: return "Abrir licença"
        case .russian: return "Открыть лицензию"
        case .polish: return "Otwórz licencję"
        }
    }

    static var soundpackDeleteEllipsis: String {
        switch lang {
        case .english: return "Delete…"
        case .spanish: return "Eliminar…"
        case .french: return "Supprimer…"
        case .chinese: return "删除…"
        case .japanese: return "削除…"
        case .german: return "Löschen…"
        case .vietnamese: return "Xóa…"
        case .italian: return "Elimina…"
        case .portuguese: return "Excluir…"
        case .russian: return "Удалить…"
        case .polish: return "Usuń…"
        }
    }

    static var soundpackDelete: String {
        switch lang {
        case .english: return "Delete"
        case .spanish: return "Eliminar"
        case .french: return "Supprimer"
        case .chinese: return "删除"
        case .japanese: return "削除"
        case .german: return "Löschen"
        case .vietnamese: return "Xóa"
        case .italian: return "Elimina"
        case .portuguese: return "Excluir"
        case .russian: return "Удалить"
        case .polish: return "Usuń"
        }
    }

    static func soundpackDeleteTitle(_ name: String) -> String {
        switch lang {
        case .english: return "Delete \(name)?"
        case .spanish: return "¿Eliminar \(name)?"
        case .french: return "Supprimer \(name) ?"
        case .chinese: return "删除\(name)？"
        case .japanese: return "\(name)を削除しますか？"
        case .german: return "\(name) löschen?"
        case .vietnamese: return "Xóa \(name)?"
        case .italian: return "Eliminare \(name)?"
        case .portuguese: return "Excluir \(name)?"
        case .russian: return "Удалить \(name)?"
        case .polish: return "Usunąć \(name)?"
        }
    }

    static var soundpackDeleteRegistryMessage: String {
        switch lang {
        case .english: return "It's removed from this Mac. You can install it again from Get more."
        case .spanish: return "Se eliminará de este Mac. Puedes volver a instalarlo desde Conseguir más."
        case .french: return "Il sera supprimé de ce Mac. Vous pourrez le réinstaller depuis Obtenir plus."
        case .chinese: return "它将从这台 Mac 上移除。你可以在“获取更多”中重新安装。"
        case .japanese: return "このMacから削除されます。「さらに入手」から再インストールできます。"
        case .german: return "Es wird von diesem Mac entfernt. Du kannst es unter „Mehr laden“ erneut installieren."
        case .vietnamese: return "Gói sẽ bị xóa khỏi máy Mac này. Bạn có thể cài lại trong Tải thêm."
        case .italian: return "Verrà rimosso da questo Mac. Puoi reinstallarlo da Scarica altri."
        case .portuguese: return "Ele será removido deste Mac. Você pode instalá-lo novamente em Obter mais."
        case .russian: return "Набор будет удалён с этого Mac. Его можно снова установить в разделе «Загрузить ещё»."
        case .polish: return "Zostanie usunięty z tego Maca. Możesz zainstalować go ponownie w sekcji Pobierz więcej."
        }
    }

    static var soundpackDeleteTrashMessage: String {
        switch lang {
        case .english: return "Its folder is moved to the Trash."
        case .spanish: return "Su carpeta se moverá a la Papelera."
        case .french: return "Son dossier sera placé dans la Corbeille."
        case .chinese: return "其文件夹将被移到废纸篓。"
        case .japanese: return "フォルダはゴミ箱に移動されます。"
        case .german: return "Sein Ordner wird in den Papierkorb gelegt."
        case .vietnamese: return "Thư mục của gói sẽ được chuyển vào Thùng rác."
        case .italian: return "La sua cartella verrà spostata nel Cestino."
        case .portuguese: return "A pasta será movida para o Lixo."
        case .russian: return "Его папка будет перемещена в Корзину."
        case .polish: return "Jego folder zostanie przeniesiony do Kosza."
        }
    }

    static func soundpackByAuthor(_ author: String) -> String {
        switch lang {
        case .english: return "by \(author)"
        case .spanish: return "de \(author)"
        case .french: return "par \(author)"
        case .chinese: return "作者：\(author)"
        case .japanese: return "作者：\(author)"
        case .german: return "von \(author)"
        case .vietnamese: return "của \(author)"
        case .italian: return "di \(author)"
        case .portuguese: return "por \(author)"
        case .russian: return "автор: \(author)"
        case .polish: return "autor: \(author)"
        }
    }

    static var soundpackInstalled: String {
        switch lang {
        case .english: return "Installed"
        case .spanish: return "Instalado"
        case .french: return "Installé"
        case .chinese: return "已安装"
        case .japanese: return "インストール済み"
        case .german: return "Installiert"
        case .vietnamese: return "Đã cài"
        case .italian: return "Installato"
        case .portuguese: return "Instalado"
        case .russian: return "Установлен"
        case .polish: return "Zainstalowany"
        }
    }

    static var soundpackLibraryEmpty: String {
        switch lang {
        case .english: return "No soundpacks installed yet. Get one below or import your own."
        case .spanish: return "Aún no hay paquetes de sonido instalados. Consigue uno abajo o importa los tuyos."
        case .french: return "Aucun pack de sons installé. Obtenez-en un ci-dessous ou importez les vôtres."
        case .chinese: return "尚未安装音效包。可在下方获取或导入你自己的。"
        case .japanese: return "サウンドパックがまだありません。下で入手するか、自分のものを読み込んでください。"
        case .german: return "Noch keine Soundpakete installiert. Hol dir unten eins oder importiere eigene."
        case .vietnamese: return "Chưa cài gói âm thanh nào. Tải một gói bên dưới hoặc nhập gói của bạn."
        case .italian: return "Nessun pacchetto audio installato. Scaricane uno qui sotto o importa i tuoi."
        case .portuguese: return "Nenhum pacote de som instalado ainda. Obtenha um abaixo ou importe os seus."
        case .russian: return "Звуковые наборы ещё не установлены. Загрузите набор ниже или импортируйте свой."
        case .polish: return "Brak zainstalowanych pakietów dźwięków. Pobierz jeden poniżej lub zaimportuj własne."
        }
    }

    static var soundpackNoMatches: String {
        switch lang {
        case .english: return "No soundpacks match"
        case .spanish: return "Ningún paquete de sonido coincide"
        case .french: return "Aucun pack de sons ne correspond"
        case .chinese: return "没有匹配的音效包"
        case .japanese: return "一致するサウンドパックはありません"
        case .german: return "Keine passenden Soundpakete"
        case .vietnamese: return "Không có gói âm thanh phù hợp"
        case .italian: return "Nessun pacchetto audio corrispondente"
        case .portuguese: return "Nenhum pacote de som corresponde"
        case .russian: return "Нет подходящих звуковых наборов"
        case .polish: return "Brak pasujących pakietów dźwięków"
        }
    }

    static var soundpackFetching: String {
        switch lang {
        case .english: return "Fetching soundpacks…"
        case .spanish: return "Obteniendo paquetes de sonido…"
        case .french: return "Récupération des packs de sons…"
        case .chinese: return "正在获取音效包…"
        case .japanese: return "サウンドパックを取得中…"
        case .german: return "Soundpakete werden geladen…"
        case .vietnamese: return "Đang tải gói âm thanh…"
        case .italian: return "Caricamento pacchetti audio…"
        case .portuguese: return "Buscando pacotes de som…"
        case .russian: return "Загрузка звуковых наборов…"
        case .polish: return "Pobieranie pakietów dźwięków…"
        }
    }

    static var soundpackFetchFailed: String {
        switch lang {
        case .english: return "Failed to load soundpacks"
        case .spanish: return "No se pudieron cargar los paquetes de sonido"
        case .french: return "Impossible de charger les packs de sons"
        case .chinese: return "无法加载音效包"
        case .japanese: return "サウンドパックを読み込めませんでした"
        case .german: return "Soundpakete konnten nicht geladen werden"
        case .vietnamese: return "Không thể tải gói âm thanh"
        case .italian: return "Impossibile caricare i pacchetti audio"
        case .portuguese: return "Não foi possível carregar os pacotes de som"
        case .russian: return "Не удалось загрузить звуковые наборы"
        case .polish: return "Nie udało się wczytać pakietów dźwięków"
        }
    }

    static var soundpackRetry: String {
        switch lang {
        case .english: return "Retry"
        case .spanish: return "Reintentar"
        case .french: return "Réessayer"
        case .chinese: return "重试"
        case .japanese: return "再試行"
        case .german: return "Erneut versuchen"
        case .vietnamese: return "Thử lại"
        case .italian: return "Riprova"
        case .portuguese: return "Tentar novamente"
        case .russian: return "Повторить"
        case .polish: return "Ponów"
        }
    }

    static var soundpackNoneAvailable: String {
        switch lang {
        case .english: return "No soundpacks available"
        case .spanish: return "No hay paquetes de sonido disponibles"
        case .french: return "Aucun pack de sons disponible"
        case .chinese: return "暂无可用音效包"
        case .japanese: return "利用できるサウンドパックはありません"
        case .german: return "Keine Soundpakete verfügbar"
        case .vietnamese: return "Không có gói âm thanh nào"
        case .italian: return "Nessun pacchetto audio disponibile"
        case .portuguese: return "Nenhum pacote de som disponível"
        case .russian: return "Нет доступных звуковых наборов"
        case .polish: return "Brak dostępnych pakietów dźwięków"
        }
    }

    // MARK: - Menu Bar Soundpack Picker

    static var soundpackMenuRecent: String {
        switch lang {
        case .english: return "Recent"
        case .spanish: return "Recientes"
        case .french: return "Récents"
        case .chinese: return "最近使用"
        case .japanese: return "最近使ったもの"
        case .german: return "Zuletzt verwendet"
        case .vietnamese: return "Gần đây"
        case .italian: return "Recenti"
        case .portuguese: return "Recentes"
        case .russian: return "Недавние"
        case .polish: return "Ostatnie"
        }
    }

    static var soundpackMenuAll: String {
        switch lang {
        case .english: return "All Soundpacks"
        case .spanish: return "Todos los paquetes de sonido"
        case .french: return "Tous les packs de sons"
        case .chinese: return "全部音效包"
        case .japanese: return "すべてのサウンドパック"
        case .german: return "Alle Soundpakete"
        case .vietnamese: return "Tất cả gói âm thanh"
        case .italian: return "Tutti i pacchetti audio"
        case .portuguese: return "Todos os pacotes de som"
        case .russian: return "Все звуковые наборы"
        case .polish: return "Wszystkie pakiety dźwięków"
        }
    }

    static var soundpackMenuNone: String {
        switch lang {
        case .english: return "No soundpack"
        case .spanish: return "Sin paquete de sonido"
        case .french: return "Aucun pack de sons"
        case .chinese: return "未选择音效包"
        case .japanese: return "サウンドパックなし"
        case .german: return "Kein Soundpaket"
        case .vietnamese: return "Chưa có gói âm thanh"
        case .italian: return "Nessun pacchetto audio"
        case .portuguese: return "Nenhum pacote de som"
        case .russian: return "Нет звукового набора"
        case .polish: return "Brak pakietu dźwięków"
        }
    }

    static var soundpackMenuNext: String {
        switch lang {
        case .english: return "Next Soundpack"
        case .spanish: return "Siguiente paquete de sonido"
        case .french: return "Pack de sons suivant"
        case .chinese: return "下一个音效包"
        case .japanese: return "次のサウンドパック"
        case .german: return "Nächstes Soundpaket"
        case .vietnamese: return "Gói âm thanh tiếp theo"
        case .italian: return "Pacchetto audio successivo"
        case .portuguese: return "Próximo pacote de som"
        case .russian: return "Следующий звуковой набор"
        case .polish: return "Następny pakiet dźwięków"
        }
    }

    static var soundpackMenuPrevious: String {
        switch lang {
        case .english: return "Previous Soundpack"
        case .spanish: return "Paquete de sonido anterior"
        case .french: return "Pack de sons précédent"
        case .chinese: return "上一个音效包"
        case .japanese: return "前のサウンドパック"
        case .german: return "Vorheriges Soundpaket"
        case .vietnamese: return "Gói âm thanh trước"
        case .italian: return "Pacchetto audio precedente"
        case .portuguese: return "Pacote de som anterior"
        case .russian: return "Предыдущий звуковой набор"
        case .polish: return "Poprzedni pakiet dźwięków"
        }
    }

    static var soundpackMenuImport: String {
        switch lang {
        case .english: return "Import Soundpack…"
        case .spanish: return "Importar paquete de sonido…"
        case .french: return "Importer un pack de sons…"
        case .chinese: return "导入音效包…"
        case .japanese: return "サウンドパックを読み込む…"
        case .german: return "Soundpaket importieren …"
        case .vietnamese: return "Nhập gói âm thanh…"
        case .italian: return "Importa pacchetto audio…"
        case .portuguese: return "Importar pacote de som…"
        case .russian: return "Импортировать звуковой набор…"
        case .polish: return "Importuj pakiet dźwięków…"
        }
    }

    static var soundpackMenuManage: String {
        switch lang {
        case .english: return "Manage Soundpacks…"
        case .spanish: return "Gestionar paquetes de sonido…"
        case .french: return "Gérer les packs de sons…"
        case .chinese: return "管理音效包…"
        case .japanese: return "サウンドパックを管理…"
        case .german: return "Soundpakete verwalten …"
        case .vietnamese: return "Quản lý gói âm thanh…"
        case .italian: return "Gestisci pacchetti audio…"
        case .portuguese: return "Gerenciar pacotes de som…"
        case .russian: return "Управление звуковыми наборами…"
        case .polish: return "Zarządzaj pakietami dźwięków…"
        }
    }

    static var soundpackMenuPreviewHint: String {
        switch lang {
        case .english: return "Hold Option (⌥) to preview"
        case .spanish: return "Mantén Opción (⌥) para escuchar"
        case .french: return "Maintenez Option (⌥) pour écouter"
        case .chinese: return "按住 Option (⌥) 试听"
        case .japanese: return "Option (⌥) を押したままで試聴"
        case .german: return "Wahltaste (⌥) halten zum Anhören"
        case .vietnamese: return "Giữ Option (⌥) để nghe thử"
        case .italian: return "Tieni premuto Opzione (⌥) per ascoltare"
        case .portuguese: return "Segure Option (⌥) para ouvir"
        case .russian: return "Удерживайте Option (⌥) для прослушивания"
        case .polish: return "Przytrzymaj Option (⌥), aby odsłuchać"
        }
    }
}
