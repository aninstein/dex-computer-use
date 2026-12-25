import SwiftUI

enum TaskDetails {
    static var enabled:Bool {
        get {sharedDefaults.bool(forKey:"float.showTaskDetails")}
        set {sharedDefaults.set(newValue,forKey:"float.showTaskDetails")}
    }
}

struct TaskEffect:Decodable,Equatable {
    let id:Int
    let node,windowID,displayID,ms:Int?
    let label,state:String
    let bundle:String?
    var status:String {
        ["verified":"已核验","dispatched":"已派发","unverified":"未核验","dispatch":"已派发","unknown":"待核对","none":"未派发","manual":"旧记录，来源未核实","observed":"仅观察到结果",
         "partial":"部分输入","waiting":"等待核对","cancelled":"已取消"][state] ?? state
    }
    var surface:String {
        [bundle,displayID.map{"屏幕 \($0)"},windowID.map{"窗口 \($0)"}].compactMap{$0}.joined(separator:" · ")
    }
}

struct TaskEffectRow:View {
    let effect:TaskEffect
    var body:some View {
        VStack(alignment:.leading,spacing:3) {
            HStack {
                Text(effect.label)
                Spacer()
                Text(effect.status).foregroundStyle(effect.state=="verified" ? Color.green : .secondary)
                if let ms=effect.ms {Text("\(ms) ms").monospacedDigit()}
            }
            if !effect.surface.isEmpty {Text(effect.surface).foregroundStyle(.secondary).textSelection(.enabled)}
        }.font(.caption)
    }
}
