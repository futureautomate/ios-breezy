import SwiftUI

@main
struct BreezyApp: App {
    var body: some Scene {
        WindowGroup {
            PrompterView()
                .preferredColorScheme(.dark)   // camera + prompter screens always stay dark
                .statusBarHidden(true)
        }
    }
}

/// Launch arguments CI uses to "click" through the prototype. Demo mode never touches mic, speech or camera.
enum LaunchOptions {
    static let args = ProcessInfo.processInfo.arguments
    static var demo: Bool { args.contains("-demo") }          // fake voice: words advance on a timer
    static var record: Bool { args.contains("-record") }      // recording state (red border, ripple)
    static var lost: Bool { args.contains("-lost") }          // "lost you" state
    static var hindi: Bool { args.contains("-hindi") }
    static var collapsed: Bool { args.contains("-collapsed") } // idle: strip tucked into the island
    static var autogrow: Bool { args.contains("-autogrow") }  // start collapsed, grow after 1 s (for the video)
    static var countdown: Bool { args.contains("-countdown") }  // 3·2·1 in the strip
    static var finished: Bool { args.contains("-finished") }    // end of script
    static var review: Bool { args.contains("-review") }        // take review sheet
    static var cameraSettings: Bool { args.contains("-camera") } // camera settings sheet
    static var tune: Bool { args.contains("-tune") }          // open the Tune sheet
}
