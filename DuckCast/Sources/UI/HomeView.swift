import SwiftUI

/// QR 스캔 · 직접 입력 · 최근 연결로 PC 덕캐스트에 연결하는 첫 화면.
struct HomeView: View {
    @EnvironmentObject private var store: RecentConnectionsStore
    @EnvironmentObject private var session: DuckCastSession

    @State private var showScanner = false
    @State private var host = ""
    @State private var port = "8765"
    @State private var pin = ""
    @State private var errorMessage: String?
    /// v0.3.4 — 밖 주소(`https://….trycloudflare.com/#dc=1&c=코드`)는 코드와 화면 PIN 이 따로다.
    @State private var outsideCode = ""
    @State private var outsidePin = ""
    @State private var pendingOutside: DuckConnection?
    @State private var showOutsidePinPrompt = false
    /// v0.3.5 (#801-5) — 키체인에 남아 있는 밖 주소 세션(실패 화면에서 돌아왔거나 집 안 PC 연결 뒤에도 남는다).
    @State private var savedOutside: OutsideSession?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    hero
                    scanCard
                    resumeOutsideCard
                    manualCard
                    recentSection
                    footerNote
                }
                .padding(18)
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarHidden(true)
        }
        .fullScreenCover(isPresented: $showScanner) {
            QRScannerScreen(onCode: { code in
                handleScanned(code)
            }, onClose: {
                showScanner = false
            })
        }
        .onAppear {
            loadSavedOutside()
            if session.requestScan {
                session.requestScan = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    showScanner = true
                }
            }
        }
        .task {
            // v0.3.5 (#801-5) — 남은 시간이 다 되면 [밖 연결 이어 하기]가 사라지게 5초마다 새로 본다.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                loadSavedOutside()
            }
        }
        .alert("화면 PIN 입력", isPresented: $showOutsidePinPrompt) {
            TextField("PC 화면에 뜬 PIN", text: $outsidePin)
                .keyboardType(.numberPad)
            Button("연결") {
                connectPendingOutside()
            }
            Button("취소", role: .cancel) {
                pendingOutside = nil
                outsidePin = ""
            }
        } message: {
            Text("밖 주소 QR 에는 PIN 이 없어요. PC 덕캐스트 화면의 PIN 을 넣어 주세요. (8자리 코드는 QR에 이미 들어 있어요)")
        }
    }

    // MARK: - 머리말

    private var hero: some View {
        HStack(spacing: 12) {
            Image(systemName: "tv.and.mediabox")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 3) {
                Text("DuckCast 수신기")
                    .font(.title2.bold())
                Text("PC 화면과 소리를 아이폰·아이패드로 받아요")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 10)
    }

    // MARK: - QR 스캔

    private var scanCard: some View {
        Button {
            showScanner = true
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 3) {
                    Text("QR 코드 찍어 연결")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("PC 덕캐스트 화면에 뜬 QR 코드를 카메라로 비추면 바로 연결돼요")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 16).fill(Color(.systemBackground))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 저장된 밖 연결 이어 하기

    /// v0.3.5 (#801-5) — 키체인에 살아 있는 밖 주소 세션이 남아 있으면 바로 다시 붙는 버튼.
    @ViewBuilder
    private var resumeOutsideCard: some View {
        if let saved = savedOutside {
            Button {
                session.connect(saved.connection)
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "globe")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("외부 연결 이어 하기")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text("\(saved.host) · 남은 시간 \(ConnectionCard.clock(saved.remaining))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text("저장해 둔 밖 주소 연결이 아직 살아 있어요. 누르면 바로 다시 붙어요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 16).fill(Color(.systemBackground))
                )
            }
            .buttonStyle(.plain)
        }
    }

    /// v0.3.5 (#801-5) — 키체인의 밖 세션을 다시 읽는다(만료됐으면 지운다).
    private func loadSavedOutside() {
        let saved = OutsideSessionStore.load()
        if let saved = saved, saved.remaining > 0 {
            if savedOutside != saved { savedOutside = saved }
        } else {
            if saved != nil { OutsideSessionStore.clear() }
            if savedOutside != nil { savedOutside = nil }
        }
    }

    // MARK: - 직접 입력

    private var manualCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("직접 입력해서 연결", systemImage: "keyboard")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 8) {
                TextField("IP 주소 (예: 192.168.0.10)", text: $host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .keyboardType(.numbersAndPunctuation)
                    .textFieldStyle(.roundedBorder)
                TextField("포트", text: $port)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 74)
            }

            TextField("PIN (QR에 없으면 비워 두세요)", text: $pin)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)

            // v0.3.4 — PC v0.10.3 밖 주소: https 주소와 8자 코드, 화면 PIN 세 칸.
            Divider().padding(.vertical, 2)
            Label("밖 주소(임시 외부 주소)로 연결", systemImage: "globe")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("PC 화면의 밖 주소 QR 에 있는 https://… 주소를 위에 넣고, QR 의 8자리 코드와 PC 화면 PIN 을 넣어 주세요. 집 밖 데이터로도 덕캐스트 전체를 써요.")
                .font(.caption2)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                TextField("8자리 코드 (QR의 c=…)", text: $outsideCode)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled(true)
                    .font(.system(.footnote, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                TextField("화면 PIN", text: $outsidePin)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
            }

            if let errorMessage = errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Button {
                connectManual()
            } label: {
                Text("연결")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16).fill(Color(.systemBackground))
        )
    }

    // MARK: - 최근 연결

    @ViewBuilder
    private var recentSection: some View {
        if !store.items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("최근 연결")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                VStack(spacing: 8) {
                    ForEach(store.items) { item in
                        HStack(spacing: 10) {
                            Button {
                                session.connect(item)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "tv")
                                        .foregroundStyle(.blue)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.displayName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text("\(item.hostPort) · \(item.maskedPin)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                            .buttonStyle(.plain)

                            Button(role: .destructive) {
                                store.remove(item)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.red.opacity(0.85))
                                    .frame(width: 36, height: 36)
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 12).fill(Color(.systemBackground))
                        )
                    }
                }
            }
        }
    }

    private var footerNote: some View {
        Text("집 안에서는 같은 와이파이에서 PC 덕캐스트 앱의 '송출 시작'을 켜 두면 돼요. 밖에서는 PC 가 연 임시 외부 주소의 QR 을 찍으세요.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    // MARK: - 동작

    private func handleScanned(_ code: String) -> String? {
        do {
            let connection = try DuckConnection.parse(code)
            if connection.isOutside {
                // v0.3.4 — 밖 주소 QR 에는 PIN 이 없다. 본 뒤 화면 PIN 을 물어 들어간다(최근 연결에는 안 남김).
                pendingOutside = connection
                outsidePin = ""
                showScanner = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    showOutsidePinPrompt = true
                }
                return nil
            }
            store.add(connection)
            showScanner = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                session.connect(connection)
            }
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "덕캐스트 QR 주소가 아니에요."
        }
    }

    private func connectPendingOutside() {
        guard var connection = pendingOutside else { return }
        let pinText = DuckConnection.sanitizePin(outsidePin)
        guard pinText.count >= 4 else {
            errorMessage = "PC 화면에 뜬 PIN 을 4자리 이상 넣어 주세요."
            pendingOutside = nil
            outsidePin = ""
            return
        }
        connection.pin = pinText
        pendingOutside = nil
        outsidePin = ""
        session.connect(connection)
    }

    private func connectManual() {
        errorMessage = nil
        let rawHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawHost.lowercased().hasPrefix("https://") {
            connectOutsideManual(rawHost)
            return
        }
        var hostText = rawHost
        let lower = hostText.lowercased()
        if lower.hasPrefix("http://") {
            hostText = String(hostText.dropFirst("http://".count))
        }
        if let slash = hostText.firstIndex(of: "/") {
            hostText = String(hostText[..<slash])
        }
        if let query = hostText.firstIndex(of: "?") {
            hostText = String(hostText[..<query])
        }

        var hostPart = hostText
        var portText = port.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colon = hostText.lastIndex(of: ":"), !hostText.contains("::"),
           let parsedPort = Int(hostText[hostText.index(after: colon)...]) {
            hostPart = String(hostText[..<colon])
            portText = String(parsedPort)
        }
        hostPart = hostPart.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !hostPart.isEmpty, !hostPart.contains(" ") else {
            errorMessage = "PC의 IP 주소를 넣어 주세요. (예: 192.168.0.10)"
            return
        }
        let portNumber = Int(portText) ?? 8765
        guard portNumber > 0 && portNumber <= 65535 else {
            errorMessage = "포트 번호는 1~65535 사이여야 해요."
            return
        }

        let connection = DuckConnection(host: hostPart,
                                        port: portNumber,
                                        pin: DuckConnection.sanitizePin(pin))
        store.add(connection)
        session.connect(connection)
    }

    /// v0.3.4 — 밖 주소(`https://…`)를 손으로 넣어 연결한다. 주소·8자 코드·화면 PIN 세 칸.
    private func connectOutsideManual(_ rawHost: String) {
        // QR 문자열을 통째로 붙여 넣어도 받는다(예: https://…/#dc=1&c=ABCD1234).
        if rawHost.contains("dc=1") || rawHost.lowercased().contains("c=") {
            do {
                var parsed = try DuckConnection.parse(rawHost)
                let codeText = DuckConnection.sanitizePin(outsidePin)
                if codeText.count >= 4 { parsed.pin = codeText }
                else if !pin.isEmpty { parsed.pin = DuckConnection.sanitizePin(pin) }
                if parsed.code.count == 8, parsed.pin.count >= 4 {
                    session.connect(parsed)
                } else {
                    errorMessage = "밖 주소는 8자리 코드와 PC 화면 PIN 이 둘 다 있어야 해요."
                }
                return
            } catch {
                errorMessage = (error as? LocalizedError)?.errorDescription ?? "밖 주소를 읽지 못했어요."
                return
            }
        }
        var hostText = String(rawHost.dropFirst("https://".count))
        if let slash = hostText.firstIndex(of: "/") {
            hostText = String(hostText[..<slash])
        }
        hostText = hostText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colon = hostText.lastIndex(of: ":"), let _ = Int(hostText[hostText.index(after: colon)...]) {
            hostText = String(hostText[..<colon])
        }
        let codeText = DuckConnection.sanitizeCode(outsideCode)
        let pinText = DuckConnection.sanitizePin(outsidePin)
        guard !hostText.isEmpty, !hostText.contains(" ") else {
            errorMessage = "밖 주소의 https:// 주소를 넣어 주세요."
            return
        }
        guard codeText.count == 8 else {
            errorMessage = "QR 에 있는 8자리 코드를 넣어 주세요."
            return
        }
        guard pinText.count >= 4 else {
            errorMessage = "PC 화면의 PIN 을 넣어 주세요."
            return
        }
        session.connect(DuckConnection(host: hostText, port: 443, pin: pinText, name: "밖 주소",
                                       outside: true, code: codeText))
    }
}
