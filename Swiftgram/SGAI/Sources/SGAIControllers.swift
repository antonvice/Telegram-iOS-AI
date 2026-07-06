import AccountContext
import Display
import Foundation
import LegacyUI
import SGSwiftUI
import SwiftSignalKit
import SwiftUI
import TelegramPresentationData
import UIKit

@available(iOS 13.0, *)
private struct SGAISetupView: View {
    weak var wrapperController: LegacyController?
    let context: AccountContext

    @State private var status: SGAIStatus
    @State private var allowWiFiImageFetch: Bool = true
    @State private var isWorking: Bool = false
    @State private var statusMessage: String?
    @State private var preview: SGAIAGIPreview?
    @State private var disposable: Disposable?

    init(wrapperController: LegacyController?, context: AccountContext) {
        self.wrapperController = wrapperController
        self.context = context
        _status = State(initialValue: SGAIService.shared.status(account: context.account))
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("AI-nize")
                            .font(.largeTitle)
                            .bold()
                        Text("Bootstrap local Telegram AI for this account. Free Mode indexes the last 30 days of one-on-one private chats on this device.")
                            .foregroundColor(.secondary)
                        Text("Nothing leaves this device in Free Mode.")
                            .font(.headline)
                    }
                    .padding(.vertical, 8)
                }

                Section(header: Text("Status")) {
                    progressBar(status.progress)
                    if isWorking {
                        HStack(spacing: 10) {
                            SGAIActivityIndicator()
                                .frame(width: 20, height: 20)
                            Text(statusMessage ?? "Working...")
                                .foregroundColor(.secondary)
                        }
                    }
                    row(title: "Phase", value: status.phase.rawValue)
                    row(title: "Progress", value: progressText(status))
                    row(title: "Private chats", value: "\(status.eligiblePeers)")
                    row(title: "Messages", value: "\(status.indexedMessages) / \(status.eligibleMessages)")
                    row(title: "Chunks", value: "\(status.indexedChunks)")
                    row(title: "Model", value: [status.modelId, status.modelVersion].compactMap { $0 }.joined(separator: " / "))
                    row(title: "sqlite-vec", value: status.vectorExtensionAvailable ? "enabled" : "fallback")
                    if let error = status.lastError, !error.isEmpty {
                        Text(error)
                            .foregroundColor(.red)
                    }
                }

                Section(header: Text("Permissions")) {
                    Toggle("Fetch missing recent images on Wi-Fi", isOn: $allowWiFiImageFetch)
                    Text("Text and image embeddings are stored locally in an account-scoped sqlite database. Embedding does not anonymize messages; anonymization is only for AGI Mode preview/export. Groups, channels, secret chats, bots, and Saved Messages are excluded from Free Mode indexing.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Section {
                    Button(isWorking ? "Working..." : "Start AI-nize") {
                        startBootstrap(reset: false)
                    }
                    .disabled(isWorking)
                    Button(isWorking ? "Working..." : "Re-AI-nize") {
                        startBootstrap(reset: true)
                    }
                    .disabled(isWorking)
                    Button("Refresh Status") {
                        updateStatus(SGAIService.shared.status(account: context.account))
                    }
                }

                Section(header: Text("AGI Mode Preview")) {
                    Text("AGI Mode will eventually package heavily anonymized private-chat bundles for server-side AI. Upload is disabled in this build; this preview stays local.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Button("Generate Local Anonymized Preview") {
                        generatePreview()
                    }
                    if let preview {
                        row(title: "Messages", value: "\(preview.bundleMessageCount)")
                        row(title: "Replacements", value: "\(preview.replacementCount)")
                        Text(preview.sanitizedText.isEmpty ? "No eligible text found yet." : preview.sanitizedText)
                            .font(.footnote)
                    }
                }
            }
            .navigationBarTitle("Telegram AI", displayMode: .inline)
            .tgNavigationBackButton(wrapperController: wrapperController)
        }
        .onDisappear {
            disposable?.dispose()
        }
    }

    private func progressBar(_ value: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(.tertiarySystemFill))
                RoundedRectangle(cornerRadius: 4)
                    .fill(
                        LinearGradient(
                            gradient: Gradient(colors: [
                                Color(red: 0.16, green: 0.51, blue: 1.0),
                                Color(red: 0.61, green: 0.35, blue: 1.0),
                                Color(red: 1.0, green: 0.37, blue: 0.71)
                            ]),
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(0.0, geometry.size.width * CGFloat(min(1.0, max(0.0, value)))))
            }
        }
        .frame(height: 8)
        .padding(.vertical, 6)
    }

    private func progressText(_ status: SGAIStatus) -> String {
        if status.eligibleMessages == 0 {
            return status.phase == .ready ? "Ready" : "Waiting"
        }
        let percent = Int((status.progress * 100.0).rounded())
        return "\(percent)%"
    }

    private func row(title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value.isEmpty ? "n/a" : value)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }

    private func startBootstrap(reset: Bool) {
        disposable?.dispose()
        isWorking = true
        var pendingStatus = status
        pendingStatus.phase = .indexing
        pendingStatus.lastError = nil
        if reset {
            pendingStatus.indexedChunks = 0
            pendingStatus.indexedMessages = 0
        }
        status = pendingStatus
        statusMessage = reset ? "Rebuilding local AI index..." : "Scanning eligible private chats..."
        let signal = reset ? SGAIService.shared.reindex(account: context.account, allowWiFiImageFetch: allowWiFiImageFetch) : SGAIService.shared.bootstrap(account: context.account, allowWiFiImageFetch: allowWiFiImageFetch)
        disposable = (signal
        |> deliverOnMainQueue).start(next: { value in
            updateStatus(value)
        }, completed: {
            isWorking = false
            statusMessage = nil
        })
    }

    private func updateStatus(_ value: SGAIStatus) {
        status = value
        isWorking = isActive(value)
        statusMessage = message(for: value)
    }

    private func isActive(_ status: SGAIStatus) -> Bool {
        return status.phase == .indexing || status.phase == .initializingDatabase || status.phase == .downloadingModel
    }

    private func message(for status: SGAIStatus) -> String? {
        switch status.phase {
        case .downloadingModel:
            return "Preparing embedding model..."
        case .initializingDatabase:
            return "Opening local sqlite index..."
        case .indexing:
            if status.eligibleMessages == 0 {
                return "Scanning eligible private chats..."
            }
            return "Embedding \(status.indexedMessages) of \(status.eligibleMessages) messages..."
        case .ready:
            return "AI-nization complete."
        case .failed:
            return "AI-nization failed."
        case .notStarted, .needsConsent:
            return nil
        }
    }

    private func generatePreview() {
        disposable?.dispose()
        isWorking = true
        disposable = (SGAIService.shared.agiPreview(account: context.account)
        |> deliverOnMainQueue).start(next: { value in
            preview = value
            isWorking = false
        }, completed: {
            isWorking = false
        })
    }
}

@available(iOS 13.0, *)
private struct SGAIActivityIndicator: UIViewRepresentable {
    func makeUIView(context: Context) -> UIActivityIndicatorView {
        let view = UIActivityIndicatorView(style: .medium)
        view.hidesWhenStopped = false
        view.startAnimating()
        return view
    }

    func updateUIView(_ uiView: UIActivityIndicatorView, context: Context) {
        uiView.startAnimating()
    }
}

@available(iOS 13.0, *)
private struct SGAIAskView: View {
    weak var wrapperController: LegacyController?
    let context: AccountContext

    @State private var question: String = ""
    @State private var answer: SGAIAskResponse?
    @State private var isWorking: Bool = false
    @State private var disposable: Disposable?

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text("Ask")
                                .font(.system(size: 34, weight: .bold))
                            Text("On-device")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Color(.secondarySystemGroupedBackground).opacity(0.9)))
                        }
                        Text("Search your local Telegram memory. Free Mode keeps message text, embeddings, images, and metadata on this device.")
                            .font(.system(size: 15))
                            .foregroundColor(.secondary)
                    }
                    .padding(.top, 12)
                    
                    VStack(spacing: 14) {
                        TextField("What's up", text: $question)
                            .font(.system(size: 20))
                            .textFieldStyle(PlainTextFieldStyle())
                            .padding(.horizontal, 18)
                            .frame(height: 56)
                            .background(glassBackground(cornerRadius: 22))
                        
                        Button(action: ask) {
                            HStack {
                                Spacer()
                                Text(isWorking ? "Thinking..." : "Ask")
                                    .font(.system(size: 17, weight: .semibold))
                                Spacer()
                            }
                            .foregroundColor(.white)
                            .frame(height: 48)
                            .background(
                                Capsule().fill(
                                    LinearGradient(
                                        gradient: Gradient(colors: [
                                            Color(red: 0.16, green: 0.51, blue: 1.0),
                                            Color(red: 0.61, green: 0.35, blue: 1.0),
                                            Color(red: 1.0, green: 0.37, blue: 0.71)
                                        ]),
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                            )
                            .opacity(isWorking || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1.0)
                        }
                        .buttonStyle(PlainButtonStyle())
                        .disabled(isWorking || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(16)
                    .background(glassBackground(cornerRadius: 28))
                    
                    if let answer {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(answer.isFoundationModelGenerated ? "Apple Intelligence" : "Local Retrieval")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.secondary)
                            Text(answer.answer)
                                .font(.system(size: 18))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(18)
                        .background(glassBackground(cornerRadius: 28))
                        
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Sources")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.secondary)
                            if answer.sources.isEmpty {
                                Text("No local sources yet.")
                                    .foregroundColor(.secondary)
                            } else {
                                ForEach(answer.sources, id: \.chunkId) { source in
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(source.snippet)
                                            .font(.system(size: 15))
                                        Text("score \(String(format: "%.2f", source.score))")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                    .padding(12)
                                    .background(glassBackground(cornerRadius: 18))
                                }
                            }
                        }
                        .padding(18)
                        .background(glassBackground(cornerRadius: 28))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarTitle("Ask", displayMode: .inline)
            .tgNavigationBackButton(wrapperController: wrapperController)
        }
        .onDisappear {
            disposable?.dispose()
        }
    }
    
    @ViewBuilder
    private func glassBackground(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 15.0, *) {
            shape
                .fill(.ultraThinMaterial)
                .overlay(
                    shape.stroke(
                        LinearGradient(
                            gradient: Gradient(colors: [
                                Color.white.opacity(0.55),
                                Color(red: 0.38, green: 0.62, blue: 1.0).opacity(0.32),
                                Color(red: 1.0, green: 0.47, blue: 0.78).opacity(0.28)
                            ]),
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.0
                    )
                )
        } else {
            shape
                .fill(Color(.secondarySystemGroupedBackground))
                .overlay(shape.stroke(Color.white.opacity(0.35), lineWidth: 1.0))
        }
    }

    private func ask() {
        disposable?.dispose()
        isWorking = true
        disposable = (SGAIService.shared.ask(account: context.account, question: question)
        |> deliverOnMainQueue).start(next: { value in
            answer = value
            isWorking = false
        }, completed: {
            isWorking = false
        })
    }
}

public func sgaiSetupController(context: AccountContext) -> ViewController {
    if #available(iOS 13.0, *) {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let legacyController = LegacySwiftUIController(
            presentation: .custom,
            theme: presentationData.theme,
            strings: presentationData.strings
        )
        legacyController.statusBar.statusBarStyle = presentationData.theme.rootController.statusBarStyle.style
        legacyController.displayNavigationBar = false
        let swiftUIView = SGSwiftUIView<SGAISetupView>(
            legacyController: legacyController,
            content: {
                SGAISetupView(wrapperController: legacyController, context: context)
            }
        )
        let controller = UIHostingController(rootView: swiftUIView, ignoreSafeArea: true)
        legacyController.bind(controller: controller)
        return legacyController
    } else {
        return ViewController(navigationBarPresentationData: nil)
    }
}

public func sgaiAskController(context: AccountContext) -> ViewController {
    if #available(iOS 13.0, *) {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let legacyController = LegacySwiftUIController(
            presentation: .custom,
            theme: presentationData.theme,
            strings: presentationData.strings
        )
        legacyController.statusBar.statusBarStyle = presentationData.theme.rootController.statusBarStyle.style
        legacyController.displayNavigationBar = false
        let swiftUIView = SGSwiftUIView<SGAIAskView>(
            legacyController: legacyController,
            content: {
                SGAIAskView(wrapperController: legacyController, context: context)
            }
        )
        let controller = UIHostingController(rootView: swiftUIView, ignoreSafeArea: true)
        legacyController.bind(controller: controller)
        return legacyController
    } else {
        return ViewController(navigationBarPresentationData: nil)
    }
}
