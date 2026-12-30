import UniformTypeIdentifiers
import XCTest

/// A `.runout` project is a folder of files that has to be presented as one document. That depends
/// entirely on the Info.plist type declaration, and getting it wrong fails quietly: the iPad file
/// browser shows each project as an ordinary folder that Runout can't open.
final class DocumentTypeTests: XCTestCase {
    func testProjectTypeIsDeclaredAsAPackageOnBothPlatforms() throws {
        let platformDirectory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Platform")

        for platform in ["iOS", "macOS"] {
            let data = try Data(contentsOf: platformDirectory.appendingPathComponent("\(platform)/Info.plist"))
            let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            let declarations = try XCTUnwrap(plist["UTExportedTypeDeclarations"] as? [[String: Any]])
            let project = try XCTUnwrap(declarations.first { $0["UTTypeIdentifier"] as? String == "com.andrewgould.runout.project" })
            let parents = try XCTUnwrap(project["UTTypeConformsTo"] as? [String])

            XCTAssertTrue(parents.contains(UTType.package.identifier), "\(platform): \(parents)")
            // public.data is a single file's bytes, which contradicts being a package.
            XCTAssertFalse(parents.contains(UTType.data.identifier), "\(platform): \(parents)")
        }
    }
}
