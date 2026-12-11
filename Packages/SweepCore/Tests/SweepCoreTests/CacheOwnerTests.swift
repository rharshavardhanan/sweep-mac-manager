import Testing
@testable import SweepCore

@Suite("Cache owners")
struct CacheOwnerTests {
    let known = ["Google": "com.google.Chrome", "BraveSoftware": "com.brave.Browser"]

    @Test func bundleIDNamesAreTheirOwnOwner() {
        #expect(CacheOwner.owner(ofFolderNamed: "com.brave.Browser", knownOwners: known) == "com.brave.Browser")
        #expect(CacheOwner.owner(ofFolderNamed: "net.whatsapp.WhatsApp", knownOwners: known) == "net.whatsapp.WhatsApp")
        #expect(CacheOwner.owner(ofFolderNamed: "pro.betterdisplay.BetterDisplay", knownOwners: known)
                == "pro.betterdisplay.BetterDisplay")
    }

    @Test func plainNamesUseTheKnownTable() {
        #expect(CacheOwner.owner(ofFolderNamed: "Google", knownOwners: known) == "com.google.Chrome")
        #expect(CacheOwner.owner(ofFolderNamed: "BraveSoftware", knownOwners: known) == "com.brave.Browser")
    }

    @Test func unknownPlainNamesHaveNoOwner() {
        for name in ["node-gyp", "GeoServices", "Docker Desktop", "features_config", "PFSceneTaxonomyData_99.index",
                     "open-webui.log", "a.b", "has space.example.app"] {
            #expect(CacheOwner.owner(ofFolderNamed: name, knownOwners: known) == nil, "\(name)")
        }
    }

    @Test func dottedPrefixCountsAsRunning() {
        let running: Set = ["com.microsoft.VSCode", "com.raycast.macos"]
        #expect(CacheOwner.isRunning("com.microsoft.VSCode", among: running))
        #expect(CacheOwner.isRunning("com.microsoft.VSCode.ShipIt", among: running))
        #expect(CacheOwner.isRunning("com.raycast.macos.pasteboard", among: running))
        #expect(!CacheOwner.isRunning("com.microsoft.VSCodeX", among: running), "a prefix must end at a dot")
        #expect(!CacheOwner.isRunning("com.google.Chrome", among: running))
    }

    @Test func appleOwnersAreRecognised() {
        #expect(CacheOwner.isApple("com.apple.Music"))
        #expect(CacheOwner.isApple("COM.APPLE.helpd"))
        #expect(!CacheOwner.isApple("com.applesauce.app"))
        #expect(!CacheOwner.isApple("com.google.Chrome"))
    }
}
