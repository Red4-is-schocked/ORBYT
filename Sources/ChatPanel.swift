import SwiftUI

/// Everything under the round screen when the "Orby" game is open: the key box, then the chat.
struct OrbyChatPanel: View {
    @ObservedObject private var model = OrbyModel.shared
    @Binding var typing: Bool
    let accent: Color

    @State private var keyInput = ""
    @State private var draft = ""
    @FocusState private var focused: Bool

    init(typing: Binding<Bool>, accent: Color) {
        _typing = typing
        self.accent = accent
    }

    var body: some View {
        Group {
            if model.status == .ready {
                chatView
            } else {
                keyView
            }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: key screen

    private var keyView: some View {
        VStack(spacing: 12) {
            Text("Hi, I'm Orby 💙")
                .font(.system(.title3, design: .rounded).weight(.bold))
                .foregroundColor(.white)
            Text("Paste your free Gemini API key and I'll wake up to chat with you.")
                .font(.footnote)
                .foregroundColor(.white.opacity(0.6))
                .multilineTextAlignment(.center)

            SecureField("Gemini API key", text: $keyInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused)
                .padding(12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .foregroundColor(.white)

            Button {
                focused = false
                model.connect(key: keyInput)
            } label: {
                HStack(spacing: 8) {
                    if model.status == .validating { ProgressView().tint(.black) }
                    Text(model.status == .validating ? "Checking your key…" : "Wake up Orby")
                        .font(.system(.body, design: .rounded).weight(.semibold))
                }
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Capsule().fill(accent))
            }
            .buttonStyle(PressStyle())
            .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty || model.status == .validating)
            .opacity(keyInput.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)

            if let e = model.errorText {
                Text(e)
                    .font(.footnote)
                    .foregroundColor(Color(hex: 0xFF8A8A))
                    .multilineTextAlignment(.center)
            }

            Link("Get a free key at aistudio.google.com", destination: URL(string: "https://aistudio.google.com/apikey")!)
                .font(.footnote.weight(.semibold))
                .foregroundColor(accent)
            Text("Your key stays on this iPhone and is only sent to Google.")
                .font(.caption2)
                .foregroundColor(.white.opacity(0.4))
        }
        .padding(.horizontal, 28)
    }

    // MARK: chat screen

    private var chatView: some View {
        VStack(spacing: 8) {
            HStack {
                if !model.topic.isEmpty {
                    Text("💭 \(model.topic)")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(accent.opacity(0.15)))
                        .lineLimit(1)
                }
                Spacer()
                Menu {
                    Button("New conversation") { model.newChat() }
                    Button("Forget everything about me", role: .destructive) { model.forgetAll() }
                    Button(model.useFast ? "Smart mode 🧠 (slower)" : "Fast mode ⚡️") { model.toggleSpeed() }
                    Button("Change API key") { model.signOut() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundColor(.white.opacity(0.6))
                }
            }
            .padding(.horizontal, 18)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if model.messages.isEmpty {
                            Text("Say hi to Orby 👋")
                                .font(.footnote)
                                .foregroundColor(.white.opacity(0.5))
                                .padding(.top, 10)
                        }
                        ForEach(model.messages.suffix(60)) { m in
                            bubble(m).id(m.id)
                        }
                        if model.thinking && !model.streaming { typingDots.id("dots") }
                        if let n = model.notice {
                            Text(n)
                                .font(.footnote)
                                .foregroundColor(Color(hex: 0xFF8A8A))
                                .multilineTextAlignment(.center)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, 14)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: model.messages.count) { _ in scrollDown(proxy) }
                .onChange(of: model.messages.last?.text) { _ in scrollDown(proxy) }
                .onChange(of: model.thinking) { _ in scrollDown(proxy) }
                .onChange(of: typing) { _ in scrollDown(proxy) }
                .onAppear { scrollDown(proxy) }
            }

            HStack(spacing: 8) {
                TextField("Say something to Orby…", text: $draft)
                    .focused($focused)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .foregroundColor(.white)
                    .padding(.leading, 4)
                    .onChange(of: draft) { _ in model.touch() }
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 34))
                        .foregroundColor(canSend ? accent : Color.white.opacity(0.25))
                }
                .disabled(!canSend)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.horizontal, 14)
        }
        .onChange(of: focused) { typing = $0 }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { focused = true }
        }
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.thinking
    }

    private func send() {
        guard canSend else { return }
        let text = draft
        draft = ""
        model.send(text)
    }

    private func scrollDown(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private func bubble(_ m: OrbyMessage) -> some View {
        let mine = m.role == "user"
        return HStack {
            if mine { Spacer(minLength: 44) }
            Text(m.text)
                .font(.system(.callout, design: .rounded))
                .foregroundColor(mine ? Color.black : Color.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(mine ? accent : Color.white.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            if !mine { Spacer(minLength: 44) }
        }
    }

    private var typingDots: some View {
        HStack {
            TimelineView(.animation) { tl in
                HStack(spacing: 5) {
                    ForEach(0..<3) { i in
                        Circle()
                            .fill(Color.white)
                            .frame(width: 7, height: 7)
                            .opacity(0.3 + 0.7 * abs(sin(tl.date.timeIntervalSinceReferenceDate * 4 + Double(i) * 0.8)))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            Spacer()
        }
    }
}
