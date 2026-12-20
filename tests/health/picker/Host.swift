import UIKit

@main
final class Host: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        #if targetEnvironment(simulator)
        let source = Bundle.main.url(forResource: "report-qa", withExtension: "txt")!
        let destination = URL.documentsDirectory.appendingPathComponent("report-qa.txt")
        try! Data(contentsOf: source).write(to: destination, options: .atomic)
        #endif
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = UIViewController()
        window?.makeKeyAndVisible()
        return true
    }
}
