import Carbon
import SwiftUI

// Only register the selected chord. No global keyboard monitor or Input Monitoring permission.
@MainActor
final class Shortcut: ObservableObject {
    static let standard = "⌃⌥ 空格"
    static let modifiers = ["⌃⌥","⌥⇧","⌃⇧","⌘⇧","⌃⌘","⌥⌘","⌃⌥⌘","⌃⌥⇧","⌥⇧⌘","⌃⇧⌘","⌃⌥⇧⌘"]
    static let keys = ["空格"] + Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789").map(String.init)
    private static let codes: [UInt32] = [
        49, 0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6,
        29,18,19,20,21,23,22,26,28,25
    ]
    static let preference = "float.shortcut"
    @Published private(set) var current = UserDefaults.standard.string(forKey:preference) ?? standard
    @Published private(set) var error = ""
    private var key:EventHotKeyRef?
    private var handler:EventHandlerRef?
    private var generation:UInt32 = 0
    private var pressed = false
    var show:()->Void = {}

    @discardableResult func install(_ chord:String) -> Bool {
        error = ""
        if chord.isEmpty {
            if let key { UnregisterEventHotKey(key) }
            key = nil
            pressed = false
            current = ""
            return true
        }
        if chord == current && key != nil { return true }
        let parts = chord.components(separatedBy:" ")
        guard parts.count == 2, Self.modifiers.contains(parts[0]), let index = Self.keys.firstIndex(of:parts[1])
        else { error = "请选择组合键"; return false }
        if handler == nil {
            var events = [kEventHotKeyPressed,kEventHotKeyReleased].map {
                EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32($0))
            }
            let result = InstallEventHandler(GetApplicationEventTarget(), { _,event,context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
                    nil,MemoryLayout<EventHotKeyID>.size,nil,&id) == noErr, id.signature == 0x4F534B59
                else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<Shortcut>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated {
                    guard id.id == owner.generation else {return}
                    let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                    if down && !owner.pressed { owner.show() }
                    owner.pressed = down
                }
                return noErr
            },2,&events,Unmanaged.passUnretained(self).toOpaque(),&handler)
            guard result == noErr else {error = "无法监听快捷键"; return false}
        }
        var flags = 0
        for (symbol,flag) in [("⌃",controlKey),("⌥",optionKey),("⇧",shiftKey),("⌘",cmdKey)]
            where parts[0].contains(symbol) { flags |= flag }
        // Keep the working registration if the replacement is already taken.
        var next:EventHotKeyRef?
        let id = EventHotKeyID(signature:0x4F534B59,id:generation &+ 1)
        guard RegisterEventHotKey(Self.codes[index],UInt32(flags),id,GetApplicationEventTarget(),0,&next) == noErr
        else { error = "\(chord) 已被占用，请换一个组合"; return false }
        if let key { UnregisterEventHotKey(key) }
        key = next
        generation = id.id
        pressed = false
        current = chord
        return true
    }

    func save(_ chord:String) {
        if install(chord) { UserDefaults.standard.set(chord,forKey:Self.preference) }
    }

    deinit {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}

struct ShortcutPicker: View {
    @ObservedObject var shortcut:Shortcut
    var body:some View {
        let parts = shortcut.current.components(separatedBy:" ")
        let modifiers = parts.count == 2 ? parts[0] : "⌃⌥"
        let key = parts.count == 2 ? parts[1] : "空格"
        VStack(alignment:.trailing,spacing:6) {
            HStack {
                Picker("组合键",selection:Binding(get:{shortcut.current.isEmpty ? "" : modifiers},set:{
                    shortcut.save($0.isEmpty ? "" : $0+" "+key)
                })) {
                    Text("关闭").tag("")
                    ForEach(Shortcut.modifiers,id:\.self) { Text($0).tag($0) }
                }.frame(width:96)
                Picker("按键",selection:Binding(get:{key},set:{shortcut.save(modifiers+" "+$0)})) {
                    ForEach(Shortcut.keys,id:\.self) { Text($0).tag($0) }
                }.frame(width:78).disabled(shortcut.current.isEmpty)
                Button("恢复默认") { shortcut.save(Shortcut.standard) }
            }.labelsHidden()
            if !shortcut.error.isEmpty {Text(shortcut.error).font(.caption).foregroundStyle(.orange)}
        }
    }
}
