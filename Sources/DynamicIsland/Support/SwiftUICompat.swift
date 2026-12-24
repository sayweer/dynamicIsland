import SwiftUI

/// SwiftUI'nin `State` özellik sarmalayıcısı. Projede `@State` yerine `@ViewState` kullanılır.
///
/// macOS 27 SDK'sı `State` adını iki kez tanımlar: struct ve makro. Derleyici makroyu
/// seçer, makronun eklentisi (`SwiftUIMacros`) ise yalnızca Xcode ile gelir. Yalnız
/// Command Line Tools kurulu makinelerde derleme bu yüzden "plugin for module
/// 'SwiftUIMacros' not found" hatasıyla duruyordu.
///
/// Farklı ad şart: `typealias State = SwiftUI.State` denendi, makroyu gölgelemiyor.
/// Tip birebir aynı olduğu için davranış hiçbir SDK'da değişmez.
typealias ViewState = SwiftUI.State
