import Foundation
import Testing
@testable import Freeband

/// AES-CCM (4-byte tag) as the band uses it, against ciphertexts computed in Python with
/// `cryptography`'s `AESCCM(key, tag_length=4)` (the same library `check_vectors.py` uses). The key
/// and nonce are `check_vectors.py`'s `bytes(range(16))` and `bytes(range(48, 60))`; the ciphertext
/// column was produced by Python, never by this code.
@Suite struct ProtocolVectorTests {
    struct CCMCase: CustomTestStringConvertible, Sendable {
        let name: String
        let plaintext: Data
        let aad: Data?
        /// Ciphertext followed by the 4-byte tag.
        let sealed: Data

        var testDescription: String { name }
    }

    static let key = Data(0..<16)
    static let nonce = Data(48..<60)
    static let bindData = Data("bind-data".utf8)
    static let long = Data("BandProbe companion device test vector!".utf8)

    static let cases: [CCMCase] = [
        CCMCase(name: "empty plaintext", plaintext: Data(), aad: nil, sealed: hex("c76cbf7d")),
        CCMCase(name: "short plaintext", plaintext: Data("hello".utf8), aad: nil, sealed: hex("af0b64a54c86161f4d")),
        CCMCase(name: "multi-block plaintext", plaintext: long, aad: nil,
                sealed: hex("850f66ad737777e154492ec72450f2503e6b4f7795c9b01fc021a537c7bb8e9cb5fa31ab45db8b8c945215")),
        CCMCase(name: "exactly one block", plaintext: Data(0..<16), aad: nil,
                sealed: hex("c76f0aca27001e84396047a3452d9d318a47b0c3")),
        CCMCase(name: "plaintext with AAD", plaintext: long, aad: bindData,
                sealed: hex("850f66ad737777e154492ec72450f2503e6b4f7795c9b01fc021a537c7bb8e9cb5fa31ab45db8b07d0e9c5")),
        CCMCase(name: "empty plaintext with AAD", plaintext: Data(), aad: bindData, sealed: hex("52b51b80")),
    ]

    @Test(arguments: cases)
    func aesCCMMatchesPythonVectors(_ c: CCMCase) {
        let k = Self.key, n = Self.nonce, aad = c.aad ?? Data()

        let sealed = MiCrypto.ccmEncrypt(key: k, nonce: n, plaintext: c.plaintext, aad: aad)
        #expect(sealed == c.sealed, "encrypt differs from the Python ciphertext")

        let opened = MiCrypto.ccmDecrypt(key: k, nonce: n, ciphertextAndTag: c.sealed, aad: aad)
        #expect(opened == c.plaintext, "decrypt does not give the plaintext back")

        var tampered = c.sealed
        tampered[tampered.count - 1] ^= 1
        #expect(MiCrypto.ccmDecrypt(key: k, nonce: n, ciphertextAndTag: tampered, aad: aad) == nil,
                "a flipped tag byte was accepted")
    }

    private static func hex(_ s: String) -> Data {
        Data(stride(from: 0, to: s.count, by: 2).map { UInt8(s.dropFirst($0).prefix(2), radix: 16)! })
    }
}
