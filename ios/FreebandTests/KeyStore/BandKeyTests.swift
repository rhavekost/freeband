import Foundation
import Testing
@testable import Freeband

/// BandKey and KeyLoader.parseRegisterList beyond what the ported keystore harness reaches: the plain
/// JSON and plist shapes of a register list, the key formats it accepts, and the helpers that group and
/// name the keys of one band. Keys and addresses are made up.
@Suite struct BandKeyTests {
    private let hexA = "00112233445566778899aabbccddeeff"
    private let hexB = "ffeeddccbbaa99887766554433221100"

    @Test func maskedShowsOnlyTheLastFourCharacters() {
        let key = BandKey(hex: hexA)
        #expect(key.masked == "••••••••eeff")
        #expect(!key.masked.contains("0011"))
    }

    @Test func dataIsTheHexAsBytes() {
        let key = BandKey(hex: hexA)
        #expect(key.data == Data((0 ..< 16).map { UInt8($0 * 0x11) }))
        #expect(key.data.count == 16)
    }

    @Test func hexInitializerHasNoNameAndNoAddress() {
        let key = BandKey(hex: hexA)
        #expect(key.name == "")
        #expect(key.mac == nil)
        #expect(key.macSuffix == nil)
    }

    @Test func macSuffixIsTheLastFourHexDigits() {
        #expect(BandKey(name: "n", mac: "AA:BB:CC:DD:5E:6F", hex: hexA).macSuffix == "5E6F")
        #expect(BandKey(name: "n", mac: "aa:bb:cc:dd:5e:6f", hex: hexA).macSuffix == "5E6F")
        #expect(BandKey(name: "n", mac: "5E", hex: hexA).macSuffix == nil)
    }

    @Test func groupedByBandJoinsKeysOfOneAddressAndKeepsFirstSeenOrder() {
        let first = BandKey(name: "Band", mac: "AA:BB:CC:DD:5E:6F", hex: hexA)
        let other = BandKey(name: "Other", mac: "AA:BB:CC:DD:8F:89", hex: hexB)
        let again = BandKey(name: "Band (old)", mac: "aa:bb:cc:dd:5e:6f", hex: hexB)
        let groups = BandKey.groupedByBand([first, other, again])
        #expect(groups == [[first, again], [other]])
    }

    @Test func groupedByBandFallsBackToTheNameWithoutAnAddress() {
        let a = BandKey(name: " Mi Band ", mac: nil, hex: hexA)
        let b = BandKey(name: "mi band", mac: nil, hex: hexB)
        let c = BandKey(name: "Watch", mac: nil, hex: hexB)
        #expect(BandKey.groupedByBand([a, b, c]) == [[a, b], [c]])
    }

    @Test func bestNamePrefersProThenTheLongest() {
        let plain = BandKey(name: "Xiaomi Smart Band 10", mac: nil, hex: hexA)
        let pro = BandKey(name: "Xiaomi Smart Band 10 Pro", mac: nil, hex: hexA)
        let short = BandKey(name: "Band", mac: nil, hex: hexA)
        let blank = BandKey(name: "  ", mac: nil, hex: hexA)
        #expect(BandKey.bestName([plain, pro]) == "Xiaomi Smart Band 10 Pro")
        #expect(BandKey.bestName([short, plain]) == "Xiaomi Smart Band 10")
        #expect(BandKey.bestName([blank]) == "Xiaomi Smart Band 10")
    }

    @Test func parsesAPlainJSONRegisterList() {
        let json = """
        {"devices": [{"name": "Band A", "mac": "AA:BB:CC:DD:5E:6F", "encryptKey": "0x\(hexA.uppercased())"},
                     {"deviceName": "Band B", "bleMac": "AA:BB:CC:DD:8F:89", "encrypt_key": "\(hexB)"}]}
        """
        let keys = KeyLoader.parseRegisterList(Data(json.utf8))
        #expect(keys == [BandKey(name: "Band A", mac: "AA:BB:CC:DD:5E:6F", hex: hexA),
                         BandKey(name: "Band B", mac: "AA:BB:CC:DD:8F:89", hex: hexB)])
    }

    @Test func parsesAPlainPropertyList() throws {
        let list: [[String: Any]] = [["name": "Band P", "randomMac": "AA:BB:CC:DD:5E:6F", "encryptKey": hexA]]
        let blob = try PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0)
        #expect(KeyLoader.parseRegisterList(blob) == [BandKey(name: "Band P", mac: "AA:BB:CC:DD:5E:6F", hex: hexA)])
    }

    @Test func unnamedKeyGetsAPlaceholderName() {
        let json = "{\"encryptKey\": \"\(hexA)\"}"
        let keys = KeyLoader.parseRegisterList(Data(json.utf8))
        #expect(keys.count == 1)
        #expect(keys.first?.name == "(isimsiz)")
        #expect(keys.first?.mac == nil)
    }

    @Test func skipsKeysThatAreNotThirtyTwoHexDigits() {
        let json = """
        [{"name": "short", "encryptKey": "0011"},
         {"name": "not hex", "encryptKey": "zz112233445566778899aabbccddeeff"},
         {"name": "number", "encryptKey": 5},
         {"name": "fine", "encryptKey": "\(hexA)"}]
        """
        #expect(KeyLoader.parseRegisterList(Data(json.utf8)).map(\.name) == ["fine"])
    }

    @Test func repeatedKeysAreListedOnce() {
        let json = "[{\"name\": \"A\", \"encryptKey\": \"\(hexA)\"}, {\"name\": \"A\", \"encryptKey\": \"\(hexA)\"}]"
        #expect(KeyLoader.parseRegisterList(Data(json.utf8)).count == 1)
    }

    @Test func dataThatIsNotAListGivesNoKeys() {
        #expect(KeyLoader.parseRegisterList(Data("not a plist".utf8)).isEmpty)
        #expect(KeyLoader.parseRegisterList(Data()).isEmpty)
    }
}
