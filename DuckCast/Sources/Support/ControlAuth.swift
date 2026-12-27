import Foundation
import CryptoKit
import Security
import UIKit

/// PC DuckCast v0.10.0 '허락 기기 제어'에 쓰는 이 기기의 열쇠.
///
/// - 앱을 처음 켤 때 32바이트 무작위 열쇠를 만들어 키체인에 둔다(이 기기에만).
/// - 켤 때마다 열쇠를 보내지 않고, PC 가 낸 한 번짜리 문제에 답한다:
///   `proof = HMAC-SHA256(열쇠 32바이트, "duckcast-control-on|" + nonce)` 의 16진수 소문자.
final class ControlAuth {
    static let shared = ControlAuth()

    private let lock = NSLock()
    private let account = "control-device-key"
    private var cachedKey: Data?

    init() {
        // 첫 실행 때 열쇠를 만들어 둔다(키체인에 없으면 지금 만든다).
        _ = keyHex
    }

    /// 열쇠 32바이트의 16진수 소문자 64자.
    var keyHex: String {
        hex(keyData)
    }

    /// PC `control_devices.key_id(key)` 와 같은 기기 번호 — `sha256(열쇠 32바이트)` hex 의 앞 16자.
    ///
    /// v0.3.1 (클로드 #714) — 이 번호만으로 먼저 `on=check&id=` 를 물어, 이미 허락한 기기면
    /// 32바이트 열쇠를 http 로 다시 보내지 않는다.
    func deviceId(keyHex: String? = nil) -> String {
        let key: Data
        if let keyHex = keyHex, let parsed = ControlAuth.data(hex: keyHex), parsed.count == 32 {
            key = parsed
        } else {
            key = keyData
        }
        let digest = SHA256.hash(data: key)
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    var keyData: Data {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cachedKey { return cached }
        if let stored = KeychainStore.data(account: account), stored.count == 32 {
            cachedKey = stored
            return stored
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            bytes = (0..<32).map { _ in UInt8.random(in: 0...255) }
        }
        let data = Data(bytes)
        KeychainStore.setData(data, account: account)
        cachedKey = data
        return data
    }

    /// PC 기기 목록에 뜰 이름(아이패드·아이폰 구분). PC 는 20자까지 받는다.
    var deviceName: String {
        let raw = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = UIDevice.current.userInterfaceIdiom == .pad ? "아이패드" : "아이폰"
        let label = raw.isEmpty ? fallback : raw
        return String(label.prefix(20))
    }

    func proof(nonce: String, keyHex: String? = nil) -> String {
        let key: Data
        if let keyHex = keyHex, let parsed = ControlAuth.data(hex: keyHex), parsed.count == 32 {
            key = parsed
        } else {
            key = keyData
        }
        let message = Data(("duckcast-control-on|" + nonce).utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key))
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    private func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private static func data(hex: String) -> Data? {
        let text = hex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard text.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.count / 2)
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let value = UInt8(text[index..<next], radix: 16) else { return nil }
            bytes.append(value)
            index = next
        }
        return Data(bytes)
    }
}
