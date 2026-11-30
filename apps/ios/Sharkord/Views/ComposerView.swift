import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ComposerView: View {
    let placeholder: String
    let canUpload: Bool
    let store: ChannelMessagesStore

    @Environment(SessionStore.self) private var session
    // the input row's buttons, 44 points at the default text size and growing taller with it
    // beside the field's first line. only taller: as wide as they are tall, three of them at the
    // largest text sizes were wider than the phone and the field between them closed up
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 44
    private static var buttonWidth: CGFloat { 44 }
    // as large as a glyph gets inside a button that wide
    private static var largestGlyphSize: DynamicTypeSize { .accessibility1 }

    // picked mentions are runs in it, made into real ones when it is sent
    @State private var field = AttributedString()
    // set by hand after text goes in, which otherwise leaves the cursor where it was
    @State private var selection = AttributedTextSelection()
    @State private var attachments: [PendingAttachment] = []
    @State private var isSending = false
    @State private var errorMessage: String?
    // the attachment panel takes the keyboard's place, so the two never show together
    @State private var isPhotoPickerPresented = false
    @State private var isFileImporterPresented = false
    @State private var isCameraPresented = false
    @State private var isPollCreatorPresented = false
    @State private var photoSelection: [PhotosPickerItem] = []
    @FocusState private var isFieldFocused: Bool
    @State private var recorder = VoiceMessageRecorder()
    @State private var filePaste = FilePaste()

    @Environment(ServerListStore.self) private var servers
    @Environment(\.expandChat) private var expandChat

    private var uploadedFiles: [TemporaryFile] {
        attachments.compactMap(\.uploaded)
    }

    private var selectedAssetIds: Set<String> {
        Set(attachments.compactMap(\.assetId))
    }

    private var isUploading: Bool {
        attachments.contains { $0.state == .uploading }
    }

    private var maxFiles: Int {
        session.settings?.storageMaxFilesPerMessage ?? 0
    }

    // what the field puts in the text for a pasted picture
    private static let attachmentCharacter: Character = "\u{FFFC}"

    private var canPasteFiles: Bool {
        canUpload && store.editing == nil && attachments.count < maxFiles
    }

    private var text: String {
        String(field.characters)
    }

    private var hasText: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSend: Bool {
        !isSending && !isUploading && (hasText || !uploadedFiles.isEmpty)
    }

    // the @ or # word being typed at the end of the text, which the suggestions follow
    private var mentionQuery: (trigger: String, query: String)? {
        guard isFieldFocused, let match = text.firstMatch(of: /(?:^|\s)([@#])([^\s@#]*)$/) else {
            return nil
        }

        return (String(match.1), String(match.2))
    }

    var body: some View {
        // the composer rides on the panel the way it rides on the keyboard
        VStack(spacing: 0) {
            // ahead of the buttons once the finger moves, so a swipe across the emoji or the
            // mic button drags the panel instead of pressing them, taps still reach them
            composer
                .highPriorityGesture(panelDrag, including: store.attachPanel.isOpen ? .all : .subviews)
                // sits over the bottom of the messages, so it coming and going moves nothing
                .overlay(alignment: .top) {
                    TypingIndicator(place: store.typingPlace)
                        .alignmentGuide(.top) { $0[.bottom] }
                        .allowsHitTesting(false)
                }

            // laid out right under the composer so the two move as one, whatever the panel
            // grows to past its resting height is drawn up over the composer
            if store.attachPanel.isOpen {
                openPanel
                    .frame(height: AttachPanelModel.restingHeight, alignment: .bottom)
                    .transition(.move(edge: .bottom))
                    // escape puts it away on a mac, as it does a menu
                    .background {
                        Button("Close Panel", action: closePanel)
                            .keyboardShortcut(.cancelAction)
                            .hidden()
                    }
            }
        }
        // the mac's picker rises over the conversation above the box, its bottom at the box's top
        .overlay(alignment: .topTrailing) {
            if store.attachPanel.isPickerOpen {
                ExpressionPicker(
                    model: store.attachPanel,
                    onEmoji: insertEmoji,
                    onBackspace: deleteBackward,
                    onGif: sendGif,
                    onSticker: sendSticker
                )
                .padding(.trailing, 12)
                // its own height and a little more up from the box's top, so it sits just above
                .offset(y: -(ExpressionPicker.height + 6))
                .popTransition(scale: 0.96, anchor: .bottomTrailing)
                // escape puts it away, as it does discord's
                .background {
                    Button("Close Picker", action: closePicker)
                        .keyboardShortcut(.cancelAction)
                        .hidden()
                }
            }
        }
        .animation(Motion.quick, value: store.attachPanel.isPickerOpen)
        .modifier(PanelSlide(model: store.attachPanel))
        // runs on behind the keyboard, whose rounded top corners would otherwise show the
        // window's black
        .background(Theme.chatBackground.ignoresSafeArea())
        .photosPicker(
            isPresented: $isPhotoPickerPresented,
            selection: $photoSelection,
            maxSelectionCount: max(1, maxFiles - attachments.count),
            matching: .any(of: [.images, .videos])
        )
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true,
            onCompletion: importFiles
        )
        // handed over by hand: on a mac a sheet's background is worked out before it inherits
        // anything, so a sheet reading a store it was not given crashed on opening
        .sheet(isPresented: $isPollCreatorPresented) {
            PollCreatorSheet(channelId: store.channelId)
                .environment(session)
                .environment(servers)
                .appSheet()
        }
        #if os(iOS)
        .fullScreen(isPresented: $isCameraPresented) {
            CameraPicker(onCapture: importCapture)
                .ignoresSafeArea()
                .environment(session)
                .environment(servers)
        }
        #endif
        .onChange(of: photoSelection) { _, items in
            importPhotos(items)
        }
        // leaving for another screen, the channel's own among them, drops the field's focus, or
        // swiftui gives it back on the way back and the keyboard comes up unasked
        .onDisappear(perform: unfocusField)
        #if os(macOS)
        .onAppear(perform: FilePaste.prepare)
        #endif
        // a tap on the field while the panel is up hands over to the keyboard
        .onChange(of: isFieldFocused) { _, isFocused in
            // on an ipad the keyboard wants the whole width, the list beside the chat gives way
            if isFocused, let expandChat {
                expandChat()
            }

            if isFocused && store.attachPanel.isOpen && !store.attachPanel.isHandingOff {
                store.attachPanel.beginHandoffToKeyboard()
            }

            if isFocused {
                Task {
                    installFilePaste()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: KeyboardNotifications.didShow)) { _ in
            // another screen's text view must keep its own paste
            if isFieldFocused {
                installFilePaste()
            }

            if store.attachPanel.isHandingOff && store.attachPanel.isOpen {
                store.attachPanel.finishHandoffToKeyboard()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: KeyboardNotifications.didHide)) { _ in
            if store.attachPanel.isHandingOff && store.attachPanel.isOpen {
                store.attachPanel.finishHandoffToPanel()
            }

            store.attachPanel.endSearch()
        }
        .onReceive(NotificationCenter.default.publisher(for: KeyboardNotifications.willChangeFrame), perform: keyboardWillChange)
        // any change counts as typing, deleting and punctuation included, as on the web, but
        // not the field being cleared after a send or a draft being loaded for an edit
        .onChange(of: text) { old, new in
            // a pasted picture lands as an attachment character the field can't show, which sent
            // a blank message. it comes out, and what was copied joins the message instead
            if new.contains(Self.attachmentCharacter) {
                // removing through the character view traps on the attachment's run
                var cleaned = field

                while let range = cleaned.range(of: String(Self.attachmentCharacter)) {
                    cleaned.removeSubrange(range)
                }

                field = cleaned
                selection = AttributedTextSelection(insertionPoint: field.endIndex)

                if canPasteFiles {
                    paste(Platform.pasteboardItems)
                }

                return
            }

            if !new.isEmpty && store.editing == nil {
                session.signalTyping(channelId: store.channelId, parentMessageId: store.typingPlace.parentMessageId)
            }

            if new.count > old.count {
                resolveTypedMention()
            }
        }
        .onChange(of: store.editing) { _, message in
            if let message {
                let editable = ComposerMention.editable(from: message.content ?? "", in: session)

                field = ComposerMention.field(from: HTMLText.markdown(from: editable.html), mentions: editable.mentions)
                selection = AttributedTextSelection(insertionPoint: field.endIndex)
                // as with a mention, the field takes the keyboard so the edit can start at once
                isFieldFocused = true
            }
        }
        .onChange(of: store.replyingTo?.id) { _, id in
            if id != nil {
                isFieldFocused = true
            }
        }
        .onChange(of: store.pendingMention) { _, mention in
            guard let mention else {
                return
            }

            field += mention.fieldText + AttributedString(" ")
            selection = AttributedTextSelection(insertionPoint: field.endIndex)
            store.pendingMention = nil
            // the menu it came from is closing, the field takes the keyboard to carry on typing
            isFieldFocused = true
        }
    }

    // a poll is a message of its own, so not one inside a thread
    private var pollAction: (() -> Void)? {
        guard store.scope == .channel, session.supports(.polls) else {
            return nil
        }

        return openPollCreator
    }

    private var areAttachmentsOpen: Bool {
        store.attachPanel.isOpen && store.attachPanel.kind == .attachments
    }

    private var areExpressionsOpen: Bool {
        store.attachPanel.isOpen && store.attachPanel.kind == .expressions
    }

    // the buttons turn back the moment the keyboard starts sliding up over the panel, not once
    // the handoff has finished and the panel has actually closed under it
    private var isPanelShown: Bool {
        store.attachPanel.isOpen && !store.attachPanel.isCoveredByKeyboard
    }

    private var showsCloseAttachments: Bool {
        isPanelShown && store.attachPanel.kind == .attachments
    }

    private var showsKeyboardButton: Bool {
        isPanelShown && store.attachPanel.kind == .expressions
    }

    @ViewBuilder
    private var openPanel: some View {
        switch store.attachPanel.kind {
        case .attachments:
            attachmentPanel
        case .expressions:
            ExpressionPanel(
                model: store.attachPanel,
                onEmoji: insertEmoji,
                onBackspace: deleteBackward,
                onGif: sendGif,
                onSticker: sendSticker
            )
        }
    }

    private var attachmentPanel: some View {
        AttachmentPanel(
            selectedIds: selectedAssetIds,
            canAddMore: attachments.count < maxFiles,
            onToggle: toggleAsset,
            onCamera: openCamera,
            onPhotos: openPhotoPicker,
            onPoll: pollAction,
            onFiles: openFileImporter,
            model: store.attachPanel
        )
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(Theme.redText)
            }

            if let mode = modeTitle {
                ModeBar(title: mode, onCancel: cancelMode)
            }

            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(attachments) { attachment in
                            AttachmentChip(attachment: attachment, onRemove: { remove(attachment) })
                        }
                    }
                }
            }

            if let mentionQuery, !recorder.isRecording {
                MentionSuggestions(trigger: mentionQuery.trigger, query: mentionQuery.query, onPick: pickMention)
            }

            if recorder.isRecording {
                RecordingBar(recorder: recorder, onCancel: cancelRecording, onSend: sendRecording)
                    .dynamicTypeSize(...Self.largestGlyphSize)
                    .cappedGlyphLargeContent()
            } else {
                inputRow
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.chatBackground)
    }

    private var modeTitle: String? {
        if store.editing != nil {
            return String(localized: "Editing message")
        }

        if let reply = store.replyingTo {
            let name = reply.userId.flatMap { session.usersById[$0]?.name } ?? String(localized: "a message")

            return String(localized: "Replying to \(name)")
        }

        return nil
    }

    // discord's row: attach, the field with emoji and the mic inside, send once there is text
    private var inputRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if canUpload && store.editing == nil && Platform.isMac {
                // discord's mac: a short menu by the plus, not the phone's panel of photos
                Menu {
                    Button("Upload a File", systemImage: "doc", action: openFileImporter)
                    Button("Photos", systemImage: "photo.on.rectangle", action: openPhotoPicker)

                    if let pollAction {
                        Button("Create Poll", systemImage: "chart.bar.xaxis", action: pollAction)
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .dynamicTypeSize(...Self.largestGlyphSize)
                        .cappedGlyphLargeContent()
                        .foregroundStyle(Theme.text)
                        .frame(width: 38, height: 38)
                        .background(Theme.inputBackground, in: .circle)
                        .frame(width: Self.buttonWidth, height: rowHeight)
                        .contentShape(.rect)
                        .hoverPop()
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .accessibilityLabel("Attach")
            } else if canUpload && store.editing == nil {
                // one plus turned into an x, a swapped symbol animates apart from the row as
                // it slides with the panel
                Button(action: toggleAttachPanel) {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .dynamicTypeSize(...Self.largestGlyphSize)
                        .cappedGlyphLargeContent()
                        .rotationEffect(.degrees(showsCloseAttachments ? 45 : 0))
                        .foregroundStyle(Theme.text)
                        .frame(width: 38, height: 38)
                        .background(Theme.inputBackground, in: .circle)
                        .frame(width: Self.buttonWidth, height: rowHeight)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showsCloseAttachments ? "Close Attachments" : "Attach")
            }

            HStack(alignment: .bottom, spacing: 10) {
                ComposerField(placeholder: placeholder, text: $field, selection: $selection, isFocused: $isFieldFocused, onSubmit: sendIfReady)
                    // a copied file, which the field itself does not take, through the system's paste
                    .pasteDestination(for: PickedMedia.self, action: pasteFiles, validator: validatePaste)

                if Platform.isMac {
                    // discord's mac: gifs, stickers and emoji each a button in the box
                    HStack(spacing: 12) {
                        if session.supports(.gifs) {
                            ExpressionButton(title: "GIFs", action: openGifs) {
                                Text("GIF")
                                    .font(.system(size: 10, weight: .heavy))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 2)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 4)
                                            .strokeBorder(lineWidth: 1.6)
                                    }
                            }
                        }

                        if session.supports(.stickers) {
                            ExpressionButton(title: "Stickers", action: openStickers) {
                                Image(systemName: "note.text")
                                    .font(.system(size: 18, weight: .semibold))
                            }
                        }

                        FunEmojiButton(action: openEmoji)
                    }
                    // centered on the first line, as the mic and the field's text are
                    .frame(height: rowHeight)
                } else {
                    // discord's emoji button turns into a keyboard one while the panel is up
                    Button(action: toggleExpressions) {
                        Label(
                            showsKeyboardButton ? "Keyboard" : "Emoji",
                            systemImage: showsKeyboardButton ? "keyboard" : "face.smiling.inverse"
                        )
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .dynamicTypeSize(...Self.largestGlyphSize)
                        .cappedGlyphLargeContent()
                        .foregroundStyle(Theme.muted)
                        .frame(width: Self.buttonWidth, height: rowHeight)
                        .contentShape(.rect)
                    }
                }

                if canRecord {
                    Button(action: startRecording) {
                        Label("Voice Message", systemImage: "mic.fill")
                            .labelStyle(.iconOnly)
                            .font(.title3)
                            .dynamicTypeSize(...Self.largestGlyphSize)
                            .cappedGlyphLargeContent()
                            .foregroundStyle(Theme.muted)
                            .frame(width: Self.buttonWidth, height: rowHeight)
                            .contentShape(.rect)
                    }
                        .contentShape(.rect)
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .background(Theme.inputBackground, in: .rect(cornerRadius: 20))

            if canSend {
                Button(action: send) {
                    Label("Send", systemImage: store.editing == nil ? "paperplane.fill" : "checkmark")
                        .labelStyle(.iconOnly)
                        .font(.body)
                        .dynamicTypeSize(...Self.largestGlyphSize)
                        .cappedGlyphLargeContent()
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(Theme.blurple, in: .circle)
                        .frame(width: Self.buttonWidth, height: rowHeight)
                        .contentShape(.circle)
                }
                    .contentShape(.rect)
                    .popTransition()
            }
        }
        .animation(Motion.quick, value: canSend)
    }

    // a voice message is a file, so it needs uploads, and there is nothing to record over text
    private var canRecord: Bool {
        canUpload && !hasText && attachments.isEmpty && store.editing == nil
    }

    // while searching the panel's content ends at the keyboard's top, moving with it in the
    // keyboard's own animation
    private func keyboardWillChange(_ notification: Notification) {
        #if os(iOS)
        guard
            store.attachPanel.isSearching,
            let info = notification.userInfo,
            let frame = info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
            let window = UIApplication.shared.topViewController?.view.window
        else {
            return
        }

        let duration = info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        let covered = max(0, window.bounds.height - frame.minY - window.safeAreaInsets.bottom)

        withAnimation(.easeOut(duration: duration)) {
            store.attachPanel.keyboardWillChange(inset: covered)
        }
        #endif
    }

    // the expression panel in the keyboard's place, or the keyboard back in the panel's
    private func toggleExpressions() {
        if areExpressionsOpen {
            store.attachPanel.beginHandoffToKeyboard()
            isFieldFocused = true
        } else if areAttachmentsOpen {
            store.attachPanel.switchTo(.expressions)
        } else if isFieldFocused {
            store.attachPanel.openUnderKeyboard(.expressions)
            isFieldFocused = false
        } else {
            store.attachPanel.open(.expressions)
        }
    }

    private func closePanel() {
        store.attachPanel.close()
    }

    private func openGifs() {
        openExpressions(on: .gifs)
    }

    private func openStickers() {
        openExpressions(on: .stickers)
    }

    private func openEmoji() {
        openExpressions(on: .emoji)
    }

    // the mac's buttons: one opens the picker on its own tab, again on the same tab closes it
    private func openExpressions(on tab: ExpressionPanel.Tab) {
        let panel = store.attachPanel

        if panel.isPickerOpen && panel.expressionTab == tab {
            panel.isPickerOpen = false
            return
        }

        panel.expressionTab = tab
        panel.isPickerOpen = true
    }

    private func closePicker() {
        store.attachPanel.isPickerOpen = false
    }

    private func unfocusField() {
        isFieldFocused = false
    }

    private func deleteBackward() {
        if !field.characters.isEmpty {
            field.characters.removeLast()
        }
    }

    private func sendGif(_ gif: Gif) {
        sendExpression(content: gif.url, stickerId: nil)
    }

    private func sendSticker(_ sticker: Sticker) {
        sendExpression(content: "", stickerId: sticker.id)
    }

    private func sendExpression(content: String, stickerId: Int?) {
        errorMessage = nil
        // sent, the mac's picker goes, as discord's does
        store.attachPanel.isPickerOpen = false

        Task {
            do {
                try await store.sendExpression(content: content, stickerId: stickerId)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // the @ or # word being typed becomes the picked name, with a space to carry on after it
    private func pickMention(_ mention: ComposerMention) {
        let text = text

        guard let range = text.range(of: "[@#][^\\s@#]*$", options: .regularExpression) else {
            return
        }

        let start = field.index(field.startIndex, offsetByCharacters: text.distance(from: text.startIndex, to: range.lowerBound))

        field.replaceSubrange(start..<field.endIndex, with: mention.fieldText + AttributedString(" "))
        selection = AttributedTextSelection(insertionPoint: field.endIndex)
    }

    // a name typed out in full and followed by a space becomes its mention, as if picked
    private func resolveTypedMention() {
        let text = text

        guard
            let match = text.firstMatch(of: /(?:^|\s)([@#][^\s@#]+) $/),
            let mention = ComposerMention.matching(String(match.1), in: session)
        else {
            return
        }

        let start = field.index(field.startIndex, offsetByCharacters: text.distance(from: text.startIndex, to: match.1.startIndex))

        // a picked channel reads as #name too, and is already its mention
        guard field[start..<field.index(afterCharacter: start)][ComposerMentionAttribute.self] == nil else {
            return
        }

        field.replaceSubrange(start..<field.endIndex, with: mention.fieldText + AttributedString(" "))
        selection = AttributedTextSelection(insertionPoint: field.endIndex)
    }

    private func insertEmoji(_ shortcode: String) {
        let entry = EmojiCatalog.find(shortcode)

        field += AttributedString(entry?.emoji ?? ":\(shortcode):")
    }

    private func toggleAttachPanel() {
        // with the keyboard up the panel takes its place and the x gives it back, each sliding
        // over the other at the same height so the composer holds still. otherwise the panel
        // slides in and out on its own, the composer riding on it
        if areExpressionsOpen {
            store.attachPanel.switchTo(.attachments)
        } else if store.attachPanel.isOpen {
            if store.attachPanel.returnsToKeyboard {
                store.attachPanel.beginHandoffToKeyboard()
                isFieldFocused = true
            } else {
                store.attachPanel.close()
            }
        } else if isFieldFocused {
            store.attachPanel.openUnderKeyboard(.attachments)
            isFieldFocused = false
        } else {
            store.attachPanel.open(.attachments)
        }
    }

    // a swipe down on the composer drags an open panel down with it, like the keyboard
    private var panelDrag: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { value in
                if value.translation.height > 0 {
                    store.attachPanel.drag(value.translation.height)
                }
            }
            .onEnded { value in
                if store.attachPanel.isDragging {
                    store.attachPanel.release(predicted: value.predictedEndTranslation.height, velocity: value.velocity.height)
                }
            }
    }

    // the panel stays behind the sheet, so backing out of a poll lands back on it
    private func openPollCreator() {
        isPollCreatorPresented = true
    }

    private func openPhotoPicker() {
        isPhotoPickerPresented = true
    }

    private func openFileImporter() {
        isFileImporterPresented = true
    }

    private func openCamera() {
        guard attachments.count < maxFiles else {
            return
        }

        isCameraPresented = true
    }

    private func cancelMode() {
        if store.editing != nil {
            field = AttributedString()
        }

        store.composerMode = .composing
    }

    // the call already holds the microphone
    private func startRecording() {
        guard servers.voiceSession == nil else {
            errorMessage = String(localized: "Leave the voice channel to record a voice message.")
            return
        }

        errorMessage = nil

        Task {
            do {
                try await recorder.start()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func cancelRecording() {
        recorder.cancel()
    }

    // sent straight away like discord's, it goes up as an ordinary audio file
    private func sendRecording() {
        guard let url = recorder.finish() else {
            return
        }

        guard let address = session.address, let token = session.token else {
            return
        }

        isSending = true

        Task {
            do {
                let file = try await UploadAPI.upload(fileAt: url, name: "voice-message.m4a", to: address, token: token)

                try await store.send("", files: [file])
            } catch {
                errorMessage = error.localizedDescription
            }

            try? FileManager.default.removeItem(at: url)
            isSending = false
        }
    }

    // the return key has no button to hide while there is nothing to send
    private func sendIfReady() {
        if canSend {
            send()
        }
    }

    private func send() {
        let draft = ComposerMention.resolvingTyped(in: ComposerMention.draft(of: field), session: session)
        let files = uploadedFiles

        // text alone shows in the chat at once, so the box empties at once for the next
        // message, and gets it back if the send fails
        guard store.editing != nil || !files.isEmpty || draft.text.hasPrefix("/") else {
            return sendText(draft)
        }

        isSending = true
        errorMessage = nil

        Task {
            do {
                if let editing = store.editing {
                    try await store.edit(editing, to: draft.text, mentions: draft.mentions)
                } else {
                    try await store.send(draft.text, files: files, mentions: draft.mentions)
                    session.typing.resetSignal(in: store.typingPlace)
                }

                field = AttributedString()
                attachments = []
            } catch {
                errorMessage = error.localizedDescription
            }

            isSending = false
        }
    }

    private func sendText(_ draft: (text: String, mentions: [ComposerMention])) {
        let sentField = field

        errorMessage = nil
        field = AttributedString()
        attachments = []
        session.typing.resetSignal(in: store.typingPlace)

        Task {
            do {
                try await store.send(draft.text, files: [], mentions: draft.mentions)
            } catch {
                errorMessage = error.localizedDescription

                if field.characters.isEmpty {
                    field = sentField
                }
            }
        }
    }

    private func remove(_ attachment: PendingAttachment) {
        attachments.removeAll { $0.id == attachment.id }

        // the error line is the failed upload's, so it goes with the last failed file
        if attachment.state == .failed && !attachments.contains(where: { $0.state == .failed }) {
            errorMessage = nil
        }

        if let uploaded = attachment.uploaded {
            Task { await session.deleteTemporaryFile(uploaded) }
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else {
            return
        }

        photoSelection = []

        for item in items {
            let attachment = PendingAttachment(name: "Photo")

            attachments.append(attachment)

            Task {
                do {
                    guard let picked = try await item.loadTransferable(type: PickedMedia.self) else {
                        throw AuthAPI.RequestError(message: "That item could not be loaded.")
                    }

                    await upload(attachment.id, fileURL: picked.url)
                } catch {
                    fail(attachment.id, error)
                }
            }
        }
    }

    // copied text is the field's own to paste, as text rather than a file
    private func validatePaste(_ files: [PickedMedia]) -> [PickedMedia] {
        guard canPasteFiles else {
            return []
        }

        return files.filter { file in
            let type = UTType(filenameExtension: file.url.pathExtension)

            return type?.conforms(to: .text) != true
        }
    }

    private func pasteFiles(_ files: [PickedMedia]) {
        for file in files.prefix(max(0, maxFiles - attachments.count)) {
            let attachment = PendingAttachment(name: file.url.lastPathComponent)

            attachments.append(attachment)

            Task {
                await upload(attachment.id, fileURL: file.url)
            }
        }
    }

    // the text view comes and goes with the field, so this runs each time it takes focus
    private func installFilePaste() {
        filePaste.canTakeFiles = { canPasteFiles }
        filePaste.onFiles = { paste($0) }
        filePaste.install()
    }

    private func paste(_ providers: [NSItemProvider]) {
        for provider in providers.prefix(max(0, maxFiles - attachments.count)) {
            let attachment = PendingAttachment(name: provider.suggestedName ?? "File")

            attachments.append(attachment)

            _ = provider.loadTransferable(type: PickedMedia.self) { result in
                Task { @MainActor in
                    switch result {
                    case .success(let picked):
                        await upload(attachment.id, fileURL: picked.url)
                    case .failure(let error):
                        fail(attachment.id, error)
                    }
                }
            }
        }
    }

    // tapping a photo in the panel adds it to the message, tapping it again takes it back out
    private func toggleAsset(_ asset: PHAsset) {
        if let attachment = attachments.first(where: { $0.assetId == asset.localIdentifier }) {
            remove(attachment)
            return
        }

        let attachment = PendingAttachment(
            name: asset.mediaType == .video ? "Video" : "Photo",
            assetId: asset.localIdentifier
        )

        attachments.append(attachment)

        Task {
            do {
                let url = try await PhotoLibrary.export(asset)

                await upload(attachment.id, fileURL: url)
            } catch {
                fail(attachment.id, error)
            }
        }
    }

    private func importCapture(_ url: URL) {
        let attachment = PendingAttachment(name: url.lastPathComponent)

        attachments.append(attachment)

        Task {
            await upload(attachment.id, fileURL: url)
        }
    }

    private func importFiles(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else {
            return
        }

        for url in urls.prefix(max(0, maxFiles - attachments.count)) {
            let attachment = PendingAttachment(name: url.lastPathComponent)

            attachments.append(attachment)

            // files from the picker live outside the sandbox, so copy them while access is granted
            let accessing = url.startAccessingSecurityScopedResource()
            let copy = try? TemporaryCopy.make(of: url)

            if accessing {
                url.stopAccessingSecurityScopedResource()
            }

            Task {
                if let copy {
                    await upload(attachment.id, fileURL: copy)
                } else {
                    fail(attachment.id, AuthAPI.RequestError(message: "That file could not be read."))
                }
            }
        }
    }

    private func upload(_ id: UUID, fileURL: URL) async {
        guard let address = session.address, let token = session.token else {
            return
        }

        let name = fileURL.lastPathComponent
        let preview = ImageThumbnail.make(of: fileURL)

        update(id) {
            $0.name = name
            $0.preview = preview
        }

        do {
            let uploaded = try await UploadAPI.upload(fileAt: fileURL, name: name, to: address, token: token)

            update(id) { $0.state = .uploaded(uploaded) }
        } catch {
            fail(id, error)
        }

        try? FileManager.default.removeItem(at: fileURL)
    }

    private func fail(_ id: UUID, _ error: Error) {
        update(id) { $0.state = .failed }
        errorMessage = error.localizedDescription
    }

    private func update(_ id: UUID, _ change: (inout PendingAttachment) -> Void) {
        guard let index = attachments.firstIndex(where: { $0.id == id }) else {
            return
        }

        change(&attachments[index])
    }
}

struct PendingAttachment: Identifiable, Equatable {
    enum State: Equatable {
        case uploading
        case uploaded(TemporaryFile)
        case failed
    }

    let id = UUID()
    var name: String
    var state: State = .uploading
    // the library photo it came from, so the panel can show it picked
    var assetId: String?
    var preview: PlatformImage?

    var uploaded: TemporaryFile? {
        if case .uploaded(let file) = state {
            return file
        }

        return nil
    }
}

private struct AttachmentChip: View {
    let attachment: PendingAttachment
    let onRemove: () -> Void

    var body: some View {
        if let preview = attachment.preview {
            PictureChip(preview: preview, state: attachment.state, onRemove: onRemove)
        } else {
            nameChip
        }
    }

    private var nameChip: some View {
        HStack(spacing: 6) {
            switch attachment.state {
            case .uploading:
                ProgressView()
                    .controlSize(.small)
            case .uploaded:
                Image(systemName: "doc.fill")
                    .foregroundStyle(Theme.accentText)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.redText)
            }

            Text(attachment.name)
                .font(.caption)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .frame(maxWidth: 140)

            Button("Remove", systemImage: "xmark.circle.fill", action: onRemove)
                .labelStyle(.iconOnly)
                .foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Theme.listBackground, in: .rect(cornerRadius: 8))
    }
}

// a picture by itself, with its upload's progress or failure over it
private struct PictureChip: View {
    let preview: PlatformImage
    let state: PendingAttachment.State
    let onRemove: () -> Void

    var body: some View {
        Image(platformImage: preview)
            .resizable()
            .scaledToFill()
            .frame(width: 60, height: 60)
            .clipShape(.rect(cornerRadius: Radius.media))
            .overlay {
                switch state {
                case .uploading:
                    ProgressView()
                        .controlSize(.small)
                        .padding(6)
                        .background(.black.opacity(0.4), in: .circle)
                case .uploaded:
                    EmptyView()
                case .failed:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.redText)
                }
            }
            .overlay(alignment: .topTrailing) {
                Button("Remove", systemImage: "xmark.circle.fill", action: onRemove)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.white, .black.opacity(0.6))
                    .buttonStyle(.plain)
                    .padding(3)
            }
    }
}

// photos come out of the picker, and pastes out of the pasteboard, as a file that is deleted
// when the import closure returns. any other file is taken as it is
private nonisolated struct PickedMedia: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            PickedMedia(url: try TemporaryCopy.make(of: received.file))
        }

        FileRepresentation(importedContentType: .image) { received in
            PickedMedia(url: try TemporaryCopy.make(of: received.file))
        }

        FileRepresentation(importedContentType: .data) { received in
            PickedMedia(url: try TemporaryCopy.make(of: received.file))
        }
    }
}

private nonisolated enum TemporaryCopy {
    static func make(of url: URL) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let target = directory.appending(path: url.lastPathComponent)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: url, to: target)

        return target
    }
}

// what the composer is doing besides a new message, replying or editing, with a way out
private struct ModeBar: View {
    let title: String
    let onCancel: () -> Void

    var body: some View {
        HStack {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)

            Spacer()

            Button("Cancel", systemImage: "xmark.circle.fill", action: onCancel)
                .labelStyle(.iconOnly)
                .foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 4)
    }
}

private struct RecordingBar: View {
    let recorder: VoiceMessageRecorder
    let onCancel: () -> Void
    let onSend: () -> Void

    private var elapsedText: String {
        let seconds = Int(recorder.elapsed)

        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onCancel) {
                Label("Cancel", systemImage: "trash.fill")
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .foregroundStyle(Theme.redText)
                    .frame(width: 38, height: 38)
                    .contentShape(.rect)
            }

            HStack(spacing: 10) {
                Circle()
                    .fill(Theme.red)
                    .frame(width: 8, height: 8)

                Text(elapsedText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.header)

                HStack(alignment: .center, spacing: 2) {
                    ForEach(Array(recorder.levels.enumerated()), id: \.offset) { _, level in
                        Capsule()
                            .fill(Theme.blurple)
                            .frame(width: 3, height: max(3, CGFloat(level) * 26))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: 28, alignment: .trailing)
                .clipped()
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(Theme.inputBackground, in: .rect(cornerRadius: 20))

            Button(action: onSend) {
                Label("Send Voice Message", systemImage: "arrow.up")
                    .labelStyle(.iconOnly)
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Theme.blurple, in: .circle)
                    .contentShape(.circle)
            }
        }
    }
}


// the composer and the panel pushed down together while a drag carries them, read here so only
// this offset updates under the finger, not the composer
private struct PanelSlide: ViewModifier {
    let model: AttachPanelModel

    func body(content: Content) -> some View {
        content.offset(y: model.slideOffset)
    }
}

// discord's "someone is typing…" with its three dots, just above the message box
private struct TypingIndicator: View {
    let place: TypingTracker.Place

    @Environment(SessionStore.self) private var session

    private var names: [String] {
        session.typing.userIds(in: place).compactMap { session.usersById[$0]?.name }
    }

    private var text: AttributedString? {
        let names = names

        func bold(_ name: String) -> AttributedString {
            var part = AttributedString(name)

            part.font = .caption.bold()
            part.foregroundColor = Theme.header

            return part
        }

        switch names.count {
        case 0:
            return nil
        case 1:
            return bold(names[0]) + AttributedString(" is typing…")
        case 2:
            return bold(names[0]) + AttributedString(" and ") + bold(names[1]) + AttributedString(" are typing…")
        case 3:
            return bold(names[0]) + AttributedString(", ") + bold(names[1]) + AttributedString(" and ") + bold(names[2]) + AttributedString(" are typing…")
        default:
            return AttributedString("Several people are typing…")
        }
    }

    var body: some View {
        ZStack(alignment: .leading) {
            if let text {
                HStack(spacing: 6) {
                    TypingDots()

                    Text(text)
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    LinearGradient(
                        colors: [Theme.chatBackground.opacity(0), Theme.chatBackground],
                        startPoint: .top,
                        endPoint: .center
                    )
                }
                .transition(.opacity)
            }
        }
        .animation(Motion.fade, value: text == nil)
    }
}

private struct TypingDots: View {
    // reduce motion holds the dots still at full strength, the words alone say it
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate

            HStack(spacing: 3) {
                ForEach(0..<3) { index in
                    // each dot rises and fades a third of a beat after the one before
                    let phase = reduceMotion ? 1 : (sin((time * 2 * .pi / 1.2) - Double(index) * 0.9) + 1) / 2

                    Circle()
                        .fill(Theme.header)
                        .frame(width: 5, height: 5)
                        .opacity(0.35 + 0.65 * phase)
                        .offset(y: -2 * phase)
                }
            }
        }
        .frame(height: 10)
    }
}

// an icon in the mac's message box, brightening and bouncing up a little under the pointer
private struct ExpressionButton<Label: View>: View {
    let title: String
    let action: () -> Void
    @ViewBuilder let label: Label

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            label
                .foregroundStyle(isHovered ? Theme.header : Theme.muted)
                .frame(width: 26, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverPop(scale: 1.18)
        .onHover(perform: setHovered)
        .accessibilityLabel(title)
    }

    private func setHovered(_ hovered: Bool) {
        isHovered = hovered
    }
}

// discord's emoji button: a grey face that turns to colour and grows a touch under the pointer, a
// different face each time it is pointed at. it settles without a wobble, as apple's hovers do
private struct FunEmojiButton: View {
    private static let faces = ["😀", "😃", "😄", "😁", "😆", "😅", "🤣", "😂", "🙂", "😉", "😊", "😇", "🥰", "😍", "🤩", "😋", "😛", "😜", "🤪", "🤗", "🤭", "🤔", "😎", "🥳", "😏", "😺"]

    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var face = "😀"

    var body: some View {
        Button(action: action) {
            Text(face)
                .font(.system(size: 19))
                .grayscale(isHovered ? 0 : 1)
                .opacity(isHovered ? 1 : 0.55)
                .scaleEffect(isHovered && !reduceMotion ? 1.12 : 1)
                .frame(width: 26, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(Motion.press, value: isHovered)
        .onHover(perform: setHovered)
        .accessibilityLabel("Emoji")
    }

    private func setHovered(_ hovered: Bool) {
        if hovered {
            face = Self.faces.randomElement() ?? face
        }

        isHovered = hovered
    }
}
