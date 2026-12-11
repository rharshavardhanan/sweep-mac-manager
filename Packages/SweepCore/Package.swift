// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SweepCore",
    platforms: [.macOS(.v26)],
    products: [.library(name: "SweepCore", targets: ["SweepCore"])],
    targets: [
        // libyara 4.5.8, vendored unchanged; see Sources/CYara/VENDORED.md.
        .target(
            name: "CYara",
            exclude: ["COPYING", "VENDORED.md", "libyara/modules/module_list"],
            publicHeadersPath: "libyara/include",
            cSettings: [
                .headerSearchPath("libyara"),
                .define("HASH_MODULE"),
                .define("MACHO_MODULE"),
                .define("HAVE_COMMONCRYPTO_COMMONCRYPTO_H", to: "1"),
                .define("USE_NO_PROC"),
                .define("HAVE_SCAN_PROC_IMPL", to: "0"),
                .define("_GNU_SOURCE"),
                .define("NDEBUG", to: "1"),
                .define("BUCKETS_128", to: "1"),   // TLSH settings, as configure.ac sets them
                .define("CHECKSUM_1B", to: "1"),
                .unsafeFlags(["-w"]),
            ]
        ),
        .target(
            name: "SweepCore",
            dependencies: ["CYara"],
            resources: [.process("Cleanup/cleanup-rules.json"), .copy("Protection/sweep-test.yar")],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "SweepCoreTests",
            dependencies: ["SweepCore"],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
    ]
)
