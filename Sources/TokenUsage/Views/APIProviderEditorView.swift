import AppKit
import SwiftUI
import TokenUsageCore

enum APIProviderEditorPreset: String, CaseIterable, Identifiable {
    case openRouter
    case nusaRouter
    case customREST

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openRouter: return "OpenRouter"
        case .nusaRouter: return "NusaRouter"
        case .customREST: return "Custom API"
        }
    }
}

@MainActor
final class APIProviderEditorState: ObservableObject {
    @Published var isPresented: Bool = false
    @Published var editingID: UUID?
    @Published var preset: APIProviderEditorPreset = .openRouter
    @Published var kind: APIProviderKind = .openRouter
    @Published var name: String = "OpenRouter"
    @Published var shortTag: String = "OR"
    @Published var currency: APICurrency = .usd
    @Published var pinToMenuBar: Bool = false
    @Published var apiKeyInput: String = ""
    @Published var hasExistingKey: Bool = false
    @Published var clearSavedKey: Bool = false
    @Published var endpointURLString: String = ""
    @Published var authHeaderName: String = "Authorization"
    @Published var authHeaderPrefix: String = "Bearer "
    @Published var remainingJSONPath: String = "data.balance"
    @Published var limitJSONPath: String = "data.limit"
    @Published var todaySpendJSONPath: String = "data.usage_daily"
    @Published var sevenDaySpendJSONPath: String = "data.usage_weekly"
    @Published var thirtyDaySpendJSONPath: String = "data.usage_monthly"
    @Published var totalSpendJSONPath: String = "data.usage"
    @Published var showAdvancedPaths: Bool = false

    func startNew(preset: APIProviderEditorPreset = .openRouter) {
        self.editingID = nil
        self.apiKeyInput = ""
        self.hasExistingKey = false
        self.clearSavedKey = false
        applyPreset(preset)
        self.isPresented = true
    }

    func applyPreset(_ preset: APIProviderEditorPreset) {
        self.preset = preset
        switch preset {
        case .openRouter:
            let cfg = APIProviderConfig.openRouterPreset()
            applyConfigFields(cfg)
            showAdvancedPaths = false
        case .nusaRouter:
            let cfg = APIProviderConfig.nusaRouterPreset()
            applyConfigFields(cfg)
            showAdvancedPaths = false
        case .customREST:
            let cfg = APIProviderConfig(
                name: "Custom API",
                shortTag: "API",
                kind: .customJSON,
                currency: .usd,
                remainingJSONPath: "balance"
            )
            applyConfigFields(cfg)
            showAdvancedPaths = true
        }
    }

    func startEditing(_ config: APIProviderConfig, hasStoredKey: Bool) {
        self.editingID = config.id
        self.apiKeyInput = ""
        self.hasExistingKey = hasStoredKey
        self.clearSavedKey = false
        switch config.kind {
        case .openRouter:
            self.preset = .openRouter
        case .customJSON:
            self.preset = config.name.localizedCaseInsensitiveContains("nusa") ? .nusaRouter : .customREST
        }
        applyConfigFields(config)
        self.showAdvancedPaths = (config.kind == .customJSON)
        self.isPresented = true
    }

    private func applyConfigFields(_ config: APIProviderConfig) {
        self.kind = config.kind
        self.name = config.name
        self.shortTag = config.shortTag
        self.currency = config.currency
        self.pinToMenuBar = config.pinToMenuBar
        self.endpointURLString = config.endpointURLString
        self.authHeaderName = config.authHeaderName
        self.authHeaderPrefix = config.authHeaderPrefix
        self.remainingJSONPath = config.remainingJSONPath
        self.limitJSONPath = config.limitJSONPath
        self.todaySpendJSONPath = config.todaySpendJSONPath
        self.sevenDaySpendJSONPath = config.sevenDaySpendJSONPath
        self.thirtyDaySpendJSONPath = config.thirtyDaySpendJSONPath
        self.totalSpendJSONPath = config.totalSpendJSONPath
    }

    var isEndpointValid: Bool {
        guard kind == .customJSON else { return true }
        let trimmed = endpointURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased() else {
            return false
        }
        return scheme == "https" || scheme == "http"
    }

    var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && isEndpointValid
    }

    func buildResult() -> (config: APIProviderConfig, secretUpdate: SecretUpdate) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = APIProviderConfig(
            id: editingID ?? UUID(),
            name: trimmedName,
            shortTag: shortTag.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kind,
            currency: currency,
            pinToMenuBar: pinToMenuBar,
            endpointURLString: endpointURLString.trimmingCharacters(in: .whitespacesAndNewlines),
            authHeaderName: authHeaderName.trimmingCharacters(in: .whitespacesAndNewlines),
            authHeaderPrefix: authHeaderPrefix,
            remainingJSONPath: remainingJSONPath.trimmingCharacters(in: .whitespacesAndNewlines),
            limitJSONPath: limitJSONPath.trimmingCharacters(in: .whitespacesAndNewlines),
            todaySpendJSONPath: todaySpendJSONPath.trimmingCharacters(in: .whitespacesAndNewlines),
            sevenDaySpendJSONPath: sevenDaySpendJSONPath.trimmingCharacters(in: .whitespacesAndNewlines),
            thirtyDaySpendJSONPath: thirtyDaySpendJSONPath.trimmingCharacters(in: .whitespacesAndNewlines),
            totalSpendJSONPath: totalSpendJSONPath.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        let secretUpdate: SecretUpdate
        let trimmedSecret = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSecret.isEmpty {
            secretUpdate = .set(trimmedSecret)
        } else if clearSavedKey {
            secretUpdate = .clear
        } else {
            secretUpdate = .unchanged
        }
        return (config, secretUpdate)
    }
}

struct APIProviderEditorView: View {
    @ObservedObject var editor: APIProviderEditorState
    let onSave: (APIProviderConfig, SecretUpdate) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(editor.editingID == nil ? "Add API Provider" : "Edit API Provider")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button {
                    onCancel()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }

            if editor.editingID == nil {
                Picker("Preset", selection: Binding(
                    get: { editor.preset },
                    set: { editor.applyPreset($0) }
                )) {
                    ForEach(APIProviderEditorPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
            }

            HStack(spacing: 6) {
                TextField("Name", text: $editor.name)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))

                TextField("Tag", text: $editor.shortTag)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(width: 54)

                Picker("", selection: $editor.currency) {
                    ForEach(APICurrency.allCases, id: \.self) { currency in
                        Text(currency.displayCode).tag(currency)
                    }
                }
                .labelsHidden()
                .frame(width: 68)
                .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    SecureField(
                        editor.hasExistingKey && !editor.clearSavedKey
                            ? "Saved in Keychain (leave blank to keep)"
                            : (editor.kind == .openRouter ? "OpenRouter API or Management Key" : "Bearer Token / API Key"),
                        text: $editor.apiKeyInput
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))

                    Button {
                        if let pasted = NSPasteboard.general.string(forType: .string) {
                            editor.apiKeyInput = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 11))
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .help("Paste from clipboard")
                }

                if editor.kind == .openRouter && !editor.hasExistingKey {
                    Text("Or set OPENROUTER_API_KEY in your environment.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                if editor.hasExistingKey && editor.apiKeyInput.isEmpty && !editor.clearSavedKey {
                    Button("Remove saved Keychain key") {
                        editor.clearSavedKey = true
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
                }
            }

            if editor.kind == .customJSON {
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Balance Endpoint URL (https://...)", text: $editor.endpointURLString)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))

                    if !editor.isEndpointValid {
                        Text("Enter a valid https:// or http:// URL (or leave blank for now).")
                            .font(.system(size: 10))
                            .foregroundStyle(.red)
                    } else if editor.preset == .nusaRouter {
                        Text("NusaRouter has no public balance API yet — paste a dashboard/proxy balance endpoint URL.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }

                    DisclosureGroup("JSON Paths & Header", isExpanded: $editor.showAdvancedPaths) {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                TextField("Header", text: $editor.authHeaderName)
                                    .textFieldStyle(.roundedBorder)
                                TextField("Prefix", text: $editor.authHeaderPrefix)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 78)
                            }
                            HStack(spacing: 6) {
                                TextField("Remaining path", text: $editor.remainingJSONPath)
                                    .textFieldStyle(.roundedBorder)
                                TextField("Limit path", text: $editor.limitJSONPath)
                                    .textFieldStyle(.roundedBorder)
                            }
                            HStack(spacing: 6) {
                                TextField("Today path", text: $editor.todaySpendJSONPath)
                                    .textFieldStyle(.roundedBorder)
                                TextField("7d path", text: $editor.sevenDaySpendJSONPath)
                                    .textFieldStyle(.roundedBorder)
                            }
                            HStack(spacing: 6) {
                                TextField("30d path", text: $editor.thirtyDaySpendJSONPath)
                                    .textFieldStyle(.roundedBorder)
                                TextField("Total path", text: $editor.totalSpendJSONPath)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }
                        .font(.system(size: 10.5, design: .monospaced))
                        .padding(.top, 4)
                    }
                    .font(.system(size: 11, weight: .medium))
                }
            }

            Toggle("Pin balance to menu bar", isOn: $editor.pinToMenuBar)
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)

                Button("Save") {
                    let result = editor.buildResult()
                    onSave(result.config, result.secretUpdate)
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .disabled(!editor.canSave)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }
}
