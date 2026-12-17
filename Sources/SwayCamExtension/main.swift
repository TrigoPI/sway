import CoreMediaIO
import Foundation

// The camera extension: one virtual camera, "Sway Camera", that forwards
// what SwayCam feeds it (on its sink stream) to the apps using it (on its
// source stream). SwayCam does all the work; this only passes frames on.

let provider = CameraProvider()
CMIOExtensionProvider.startService(provider: provider.provider)
CFRunLoopRun()
