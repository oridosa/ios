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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    hero
                    scanCard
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
            if session.requestScan {
                session.requestScan = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    showScanner = true
                }
            }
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
        Text("같은 와이파이에 있어야 하며, PC 덕캐스트 앱에서 '송출 시작'을 켜 둬야 해요. PC 화면의 QR 코드에는 주소와 PIN이 함께 들어 있어요.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    // MARK: - 동작

    private func handleScanned(_ code: String) -> String? {
        do {
            let connection = try DuckConnection.parse(code)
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

    private func connectManual() {
        errorMessage = nil
        var hostText = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = hostText.lowercased()
        if lower.hasPrefix("http://") {
            hostText = String(hostText.dropFirst("http://".count))
        } else if lower.hasPrefix("https://") {
            hostText = String(hostText.dropFirst("https://".count))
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
}
