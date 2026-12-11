import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Dialogs as Dialogs
import QtQuick.Layouts
import QtQuick.Window
import "EditorMutations.js" as EditorMutations

ApplicationWindow {
    id: win
    width: 1280
    height: 820
    minimumWidth: 720
    minimumHeight: 520
    visible: true
    title: (backend.modified ? "* " : "") + backend.fileName + " - Omascribe"

    readonly property bool darkMode: backend.darkMode
    readonly property color pageColor: backend.themeBackground
    readonly property color textColor: backend.themeForeground
    readonly property color strongTextColor: backend.themeForeground
    readonly property color mutedColor: darkMode ? "#909191" : "#aeb1b5"
    readonly property color selectionFill: backend.themeSelection
    readonly property color selectionTextColor: backend.themeSelectionForeground
    // The theme's shade for panels, which the search bar, font picker and
    // tooltips sit on.
    readonly property color panelColor: backend.themePanelBackground
    // The desktop's text size knob (GNOME's text-scaling-factor, which
    // `omarchy display text size` drives) anchored so its 12px default leaves
    // the app at the sizes it was designed around, times the user's own
    // text size set with Ctrl+= / Ctrl+- / Ctrl+wheel.
    readonly property real textScale: backend.textScale
    readonly property int editorFontPixelSize: scaledSize(20)
    readonly property int footerHeight: scaledSize(40)
    readonly property string viewMode: backend.viewMode
    property bool synchronizingScroll: false
    property bool cursorEnsurePending: false
    property real scrollProgress: 0
    property bool closeConfirmed: false
    property bool searchOpen: false
    property bool searchUpdating: false
    property bool searchReplacing: false
    property var searchMatches: []
    property int searchMatchIndex: -1
    readonly property string pendingAction: session.pendingAction
    property bool replaceOpen: false
    property int lastWindowVisibility: Window.Windowed

    onVisibilityChanged: function(newVisibility) {
        if (newVisibility !== Window.Hidden && newVisibility !== Window.Minimized)
            lastWindowVisibility = newVisibility;
    }

    function pageWidth(availableWidth) {
        return Math.min(Math.round(writerFontMetrics.averageCharacterWidth * 65),
                        Math.max(1, availableWidth - scaledSize(24)));
    }

    function trackScroll(viewport, userNavigation) {
        if (synchronizingScroll || !viewport.visible
                || (scrollSync.running && !userNavigation && !viewport.userScrolling))
            return;
        var extent = Math.max(0, viewport.contentHeight - viewport.height);
        scrollProgress = extent > 0 ? Math.max(0, Math.min(1, viewport.contentY / extent)) : 0;
        if (viewMode === "split")
            alignScroll(viewport);
    }

    function alignScroll(leader) {
        synchronizingScroll = true;
        if (leader !== editorFlick && sourcePane.visible)
            editorFlick.scrollTo(scrollProgress * Math.max(0, editorFlick.contentHeight - editorFlick.height));
        if (leader !== previewFlick && previewPane.visible)
            previewFlick.scrollTo(scrollProgress * Math.max(0, previewFlick.contentHeight - previewFlick.height));
        synchronizingScroll = false;
    }

    Timer {
        id: scrollSync
        interval: 0
        onTriggered: {
            win.alignScroll(null);
            if (win.cursorEnsurePending) {
                win.cursorEnsurePending = false;
                editorFlick.ensureCursorVisible();
            }
        }
    }

    Timer {
        id: previewUpdate
        interval: 0
        onTriggered: {
            if (renderedPreview.baseUrl.toString() !== backend.previewBaseUrl.toString()) {
                // File transitions replace text before publishing the new path.
                // Update together after that transition, avoiding stale image URLs.
                renderedPreview.text = "";
                renderedPreview.baseUrl = backend.previewBaseUrl;
            }
            var sourceText = editor.rawText();
            renderedPreview.text = sourceText;
            backend.formatPreviewDocument(renderedPreview.textDocument, win.editorFontPixelSize, sourceText);
        }
    }
    Connections {
        target: editor
        function onTextChanged() { previewUpdate.restart(); }
    }
    Connections {
        target: backend
        function onFileUrlChanged() { previewUpdate.restart(); }
    }

    function focusDocument() {
        if (viewMode === "preview") renderedPreview.forceActiveFocus();
        else editor.forceActiveFocus();
    }

    onViewModeChanged: {
        scrollSync.restart();
        if (viewMode === "preview" && searchOpen) closeSearch();
        Qt.callLater(function() {
            if (!win.searchOpen) win.focusDocument();
        });
    }

    Material.theme: darkMode ? Material.Dark : Material.Light
    Material.accent: backend.themeAccent
    color: pageColor

    onClosing: function(close) {
        if (closeConfirmed)
            return;
        close.accepted = session.requestClose();
    }

    function requestOpen(url) {
        session.requestOpen(url);
    }

    FontMetrics {
        id: writerFontMetrics
        font.family: backend.editorFont
        font.pixelSize: win.editorFontPixelSize
    }

    // Every hardcoded size in the interface is expressed at text scale 1.
    function scaledSize(pixels) {
        return Math.max(1, Math.round(pixels * win.textScale));
    }

    function toggleFullScreen() {
        win.visibility = win.visibility === Window.FullScreen
            ? Window.Windowed
            : Window.FullScreen;
    }

    // Only the search field and the next and previous controls select a
    // match. When the document changes underneath, the matches follow along
    // without taking the writer's caret.
    function updateSearch(selectMatch) {
        searchDelay.stop();
        var previous = searchMatchIndex >= 0 ? searchMatches[searchMatchIndex] : 0;
        searchMatches = backend.searchMatches(searchField.text);
        searchMatchIndex = selectMatch ? (searchMatches.length > 0 ? 0 : -1)
                                       : matchAtOrAfter(previous);
        showSearchMatch(selectMatch);
    }

    function matchAtOrAfter(position) {
        for (var i = 0; i < searchMatches.length; ++i) {
            if (searchMatches[i] >= position)
                return i;
        }
        return searchMatches.length > 0 ? 0 : -1;
    }

    function showSearchMatch(selectMatch) {
        var start = searchMatchIndex >= 0 ? searchMatches[searchMatchIndex] : -1;
        searchUpdating = true;
        backend.setSearchHighlight(searchField.text, start);
        if (selectMatch && start >= 0) {
            editor.select(start, start + searchField.text.length);
            editorFlick.ensureCursorVisible();
        }
        searchUpdating = false;
    }

    // Typing in the search field waits for a pause before searching, so
    // anything that acts on the matches catches up with the field first.
    function flushSearch() {
        if (searchDelay.running)
            updateSearch(true);
    }

    function moveSearch(direction) {
        // A pending search lands on its first match, which is where the
        // writer meant to go, rather than one past it.
        if (searchDelay.running) {
            updateSearch(true);
            return;
        }
        if (searchMatches.length === 0)
            return;
        searchMatchIndex = (searchMatchIndex + direction + searchMatches.length)
                           % searchMatches.length;
        showSearchMatch(true);
    }

    // The matches stop following the field and the text while the bar is
    // closed, and a search still waiting for a pause is dropped on closing,
    // so opening the bar searches again for what the field holds.
    function openSearch(withReplace) {
        if (viewMode === "preview")
            backend.viewMode = "split";
        searchOpen = true;
        if (withReplace)
            replaceOpen = true;
        searchField.forceActiveFocus();
        searchField.selectAll();
        // A search still waiting in an open bar lands on its first match.
        updateSearch(searchDelay.running);
    }

    function closeSearch() {
        searchDelay.stop();
        // Hand focus to the editor before hiding the bar. Hiding the field
        // that holds focus leaves the input method with nothing focused for
        // a moment, and fcitx5 can then miss the next Ctrl+F.
        Qt.inputMethod.reset();
        win.focusDocument();
        searchOpen = false;
        searchUpdating = true;
        backend.setSearchHighlight("", -1);
        editor.deselect();
        searchUpdating = false;
        replaceOpen = false;
    }

    // Restyling a large document for each letter typed makes typing a word
    // stall, so the search waits until the typing pauses.
    Timer {
        id: searchDelay
        interval: 150
        onTriggered: win.updateSearch(true)
    }

    Shortcut {
        sequence: "Ctrl+S"
        context: Qt.ApplicationShortcut
        onActivated: session.requestSave()
    }

    Shortcut {
        sequence: "Ctrl+H"
        context: Qt.ApplicationShortcut
        onActivated: win.openSearch(true)
    }

    Shortcut {
        sequence: "Ctrl+B"
        context: Qt.WindowShortcut
        enabled: win.viewMode !== "preview" && editor.activeFocus
        onActivated: editor.wrapSelection("**")
    }

    Shortcut {
        sequence: "Ctrl+I"
        context: Qt.WindowShortcut
        enabled: win.viewMode !== "preview" && editor.activeFocus
        onActivated: editor.wrapSelection("*")
    }

    Shortcut {
        sequence: "Ctrl+Shift+X"
        context: Qt.WindowShortcut
        enabled: win.viewMode !== "preview" && editor.activeFocus
        onActivated: editor.wrapSelection("~~")
    }

    Shortcut {
        sequence: "Ctrl+K"
        context: Qt.WindowShortcut
        enabled: win.viewMode !== "preview" && editor.activeFocus
        onActivated: editor.insertLink()
    }

    Shortcut {
        sequences: ["Ctrl+?", "Ctrl+/", "F1"]
        context: Qt.ApplicationShortcut
        onActivated: shortcutsDialog.open()
    }

    Shortcut {
        // Ctrl++ is a different shortcut to Qt, not a shifted Ctrl+=, and it is
        // the only one a layout that puts + on its own key can reach.
        sequences: ["Ctrl+=", "Ctrl++"]
        context: Qt.ApplicationShortcut
        onActivated: backend.increaseTextSize()
    }

    Shortcut {
        sequence: "Ctrl+-"
        context: Qt.ApplicationShortcut
        onActivated: backend.decreaseTextSize()
    }

    Shortcut {
        sequence: "Ctrl+0"
        context: Qt.ApplicationShortcut
        onActivated: backend.resetTextSize()
    }

    Shortcut {
        sequence: "Ctrl+O"
        context: Qt.ApplicationShortcut
        onActivated: backend.openDialog()
    }

    Shortcut {
        sequence: "Ctrl+N"
        context: Qt.ApplicationShortcut
        onActivated: backend.newWindow()
    }

    Shortcut {
        sequence: "Ctrl+Shift+S"
        context: Qt.ApplicationShortcut
        onActivated: session.requestSaveAs()
    }

    Shortcut {
        sequence: "Ctrl+P"
        context: Qt.ApplicationShortcut
        onActivated: session.printDocument()
    }

    Shortcut {
        sequence: "Ctrl+Shift+C"
        context: Qt.ApplicationShortcut
        onActivated: backend.copyAsHtml()
    }

    Shortcut {
        sequences: ["Meta+F", "F11"]
        context: Qt.ApplicationShortcut
        onActivated: toggleFullScreen()
    }

    Shortcut {
        sequence: "Ctrl+Z"
        context: Qt.WindowShortcut
        enabled: win.viewMode !== "preview" && editor.activeFocus
        onActivated: editor.undo()
    }

    Shortcut {
        sequences: ["Ctrl+Shift+Z", "Ctrl+Y"]
        context: Qt.WindowShortcut
        enabled: win.viewMode !== "preview" && editor.activeFocus
        onActivated: editor.redo()
    }

    Shortcut {
        sequence: "Ctrl+F"
        context: Qt.ApplicationShortcut
        onActivated: win.openSearch(false)
    }

    Shortcut {
        sequence: "Ctrl+G"
        context: Qt.ApplicationShortcut
        enabled: win.searchOpen
        onActivated: win.moveSearch(1)
    }

    Connections {
        target: backend

        function onOpenDialogRequested() {
            if (typeof filePicker !== "undefined" && filePicker) {
                session.setDialog("open", true);
                filePicker.openFile(backend.suggestedOpenDirectory());
            } else {
                openFileDialog.open();
            }
        }

        function onSaveDialogRequested(suggestedUrl) {
            if (typeof filePicker !== "undefined" && filePicker) {
                session.setDialog("save", true);
                filePicker.saveFile(suggestedUrl);
            } else {
                saveFileDialog.selectedFile = suggestedUrl;
                saveFileDialog.open();
            }
        }

        // Inserting the file leaves the caret at its end; start at the top.
        function onFileOpened() {
            editor.cursorPosition = 0;
            editorFlick.scrollTo(0);
            if (win.searchOpen) {
                win.searchMatchIndex = -1;
                win.updateSearch(false);
            }
        }

        function onExternalChangeDetected(deleted, locallyModified) {
            externalChangeDialog.deleted = deleted;
            externalChangeDialog.locallyModified = locallyModified;
            externalChangeDialog.open();
        }
    }

    Connections {
        target: typeof filePicker !== "undefined" ? filePicker : null

        function onOpenSelected(url) {
            session.setDialog("open", false);
            win.requestOpen(url);
        }

        function onSaveSelected(url) {
            session.setDialog("save", false);
            session.acceptSave(url);
        }

        function onCancelled(forSave) {
            session.setDialog(forSave ? "save" : "open", false);
            if (forSave) {
                backend.fileDialogCanceled();
                session.cancelPending();
            }
        }

        function onFailed(message, forSave) {
            session.setDialog(forSave ? "save" : "open", false);
            if (forSave) {
                backend.fileDialogCanceled();
                session.cancelPending();
            }
            backend.setStatus(message);
        }
    }

    Connections {
        target: session
        function onUnsavedDecisionRequested() { unsavedChangesDialog.open(); }
        function onCloseRequested() {
            win.closeConfirmed = true;
            win.close();
        }
        function onExternalResolved() { externalChangeDialog.close(); }
    }

    // Fallback dialogs used only in isolated profiles and offscreen tests
    // where PortalFilePicker is intentionally disabled.
    Dialogs.FileDialog {
        id: openFileDialog
        objectName: "openFileDialog"
        title: qsTr("Open File")
        fileMode: Dialogs.FileDialog.OpenFile
        nameFilters: [qsTr("Markdown files") + " (*.md *.markdown)", qsTr("All files") + " (*)"]
        onAccepted: win.requestOpen(selectedFile)
        onVisibleChanged: session.setDialog("open", visible)
    }

    Dialogs.FileDialog {
        id: saveFileDialog
        objectName: "saveFileDialog"
        title: qsTr("Save File")
        fileMode: Dialogs.FileDialog.SaveFile
        nameFilters: [qsTr("Markdown files") + " (*.md *.markdown)", qsTr("All files") + " (*)"]
        onAccepted: session.acceptSave(selectedFile)
        onVisibleChanged: session.setDialog("save", visible)
        onRejected: {
            backend.fileDialogCanceled();
            session.cancelPending();
        }
    }

    UnsavedChangesDialog {
        id: unsavedChangesDialog
        objectName: "unsavedChangesDialog"
        onVisibleChanged: session.setDialog("unsaved", visible)
        onOpened: session.setDialog("unsaved", true)
        onClosed: session.setDialog("unsaved", false)
        fileName: backend.fileName
        darkMode: win.darkMode
        pageColor: win.pageColor
        textScale: win.textScale
        textColor: win.textColor
        strongTextColor: win.strongTextColor
        activeButtonColor: backend.themeAccent
        activeButtonLabelColor: backend.themeAccentForeground
        containerWidth: win.width
        containerHeight: win.height

        onDiscardRequested: session.resolvePending("discard")
        onSaveRequested: session.resolvePending("save")
        onCancelRequested: session.resolvePending("cancel")
    }

    ExternalChangeDialog {
        id: externalChangeDialog
        objectName: "externalChangeDialog"
        onVisibleChanged: session.setDialog("external", visible)
        onOpened: session.setDialog("external", true)
        onClosed: session.setDialog("external", false)
        darkMode: win.darkMode
        pageColor: win.pageColor
        textScale: win.textScale
        textColor: win.textColor
        strongTextColor: win.strongTextColor
        activeButtonColor: backend.themeAccent
        activeButtonLabelColor: backend.themeAccentForeground
        containerWidth: win.width
        containerHeight: win.height

        onKeepRequested: session.resolveExternal("keep")
        onReloadRequested: session.resolveExternal("reload")
    }

    ShortcutsDialog {
        id: shortcutsDialog
        darkMode: win.darkMode
        pageColor: win.pageColor
        textScale: win.textScale
        textColor: win.textColor
        strongTextColor: win.strongTextColor
        mutedColor: win.mutedColor
        activeButtonColor: backend.themeAccent
        activeButtonLabelColor: backend.themeAccentForeground
        versionText: typeof appVersion !== "undefined" ? appVersion : ""
        containerWidth: win.width
        containerHeight: win.height
    }

    // Right-to-left languages mirror the window; the Translator sets the
    // application's layout direction.
    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: Qt.application.layoutDirection === Qt.RightToLeft
        LayoutMirroring.childrenInherit: true

        SplitView {
            id: documentSplit
            objectName: "documentSplit"
            anchors.fill: parent
            anchors.leftMargin: 24
            anchors.rightMargin: 24
            anchors.topMargin: win.footerHeight
            anchors.bottomMargin: win.footerHeight
            orientation: Qt.Horizontal
            property real usableWidth: Math.max(1, width - win.scaledSize(6))
            onResizingChanged: {
                if (!resizing && win.viewMode === "split")
                    backend.splitRatio = sourcePane.width / usableWidth;
            }
            onWidthChanged: restoreSplitWidth()
            function restoreSplitWidth() {
                if (!resizing)
                    sourcePane.SplitView.preferredWidth = usableWidth * backend.splitRatio;
            }
            Connections {
                target: backend
                function onViewModeChanged() { documentSplit.restoreSplitWidth(); }
                function onSplitRatioChanged() { documentSplit.restoreSplitWidth(); }
            }
            handle: Rectangle {
                implicitWidth: win.scaledSize(6)
                color: "transparent"
                Rectangle {
                    anchors.centerIn: parent
                    width: 1
                    height: parent.height
                    color: backend.themeAccent
                    opacity: SplitHandle.pressed ? 0.8 : SplitHandle.hovered ? 0.5 : 0.18
                }
            }

            Item {
                id: sourcePane
                objectName: "sourcePane"
                visible: win.viewMode !== "preview"
                onWidthChanged: scrollSync.restart()
                SplitView.minimumWidth: win.viewMode === "split"
                    ? Math.min(win.scaledSize(220), documentSplit.usableWidth / 2) : 0
                SplitView.fillWidth: win.viewMode === "source"

                DocumentViewport {
                    id: editorFlick
                    objectName: "sourceViewport"
                    anchors.fill: parent
                    textScale: win.textScale
                    contentWidth: width
                    contentHeight: Math.max(height, editor.y + editor.implicitHeight + 220)
                    onContentYChanged: {
                        editor.hoveredLinkUrl = "";
                        win.trackScroll(editorFlick);
                    }
                    onScrollNavigated: win.trackScroll(editorFlick, true)
                    onZoomStep: function(direction) {
                        if (direction > 0) backend.increaseTextSize();
                        else backend.decreaseTextSize();
                    }
                    onContentHeightChanged: scrollSync.restart()
                    onHeightChanged: scrollSync.restart()
                    // Keep the editing caret within the viewport so writing past the
                    // bottom edge scrolls the page along with the text.
                    function ensureCursorVisible() {
                        if (!sourcePane.visible || scrollSync.running) return;
                        var margin = win.editorFontPixelSize * 2;
                        var cursorTop = editor.y + editor.cursorRectangle.y;
                        var cursorBottom = cursorTop + editor.cursorRectangle.height;
                        var maxContentY = Math.max(0, contentHeight - height);

                        if (cursorBottom + margin > contentY + height)
                            scrollTo(Math.min(maxContentY, cursorBottom + margin - height));
                        else if (cursorTop - margin < contentY)
                            scrollTo(Math.max(0, cursorTop - margin));
                    }

                    TextEdit {
                        id: editor
                        objectName: "sourceEditor"
                        x: Math.round((editorFlick.width - width) / 2)
                        // The resting position counts from the window's top edge, so
                        // take back the top inset the Flickable already adds.
                        y: Math.max(0, Math.max(42, Math.round(win.height * 0.05)) - win.footerHeight)
                        width: win.pageWidth(editorFlick.width)
                        height: Math.max(editorFlick.height - y - 96, implicitHeight + 20)
                        text: ""
                        textFormat: TextEdit.PlainText
                        wrapMode: TextEdit.Wrap
                        selectByMouse: true
                        persistentSelection: true
                        activeFocusOnPress: true
                        color: win.textColor
                        selectedTextColor: win.selectionTextColor
                        selectionColor: win.selectionFill
                        font.family: backend.editorFont
                        font.pixelSize: win.editorFontPixelSize
                        font.weight: Font.Normal
                        // Native rendering hints glyphs to the pixel grid, which is
                        // crispest at whole scale factors but misplaces and unevenly
                        // rasterizes glyphs at fractional ones (and goes stale when
                        // the compositor delivers the fractional scale after the
                        // first frame). Fall back to Qt's scalable renderer there.
                        renderType: Screen.devicePixelRatio % 1 === 0 ? TextEdit.NativeRendering : TextEdit.QtRendering
                        cursorDelegate: Rectangle {
                            width: 1
                            color: win.textColor
                        }
                        // Reflow changes the caret rectangle without user
                        // navigation. Keep the reading position during resizing.
                        onCursorRectangleChanged: {
                            if (win.cursorEnsurePending) editorFlick.ensureCursorVisible();
                        }
                        onCursorPositionChanged: {
                            backend.setCaretPosition(cursorPosition);
                            win.cursorEnsurePending = true;
                            scrollSync.restart();
                        }
                        onPreeditTextChanged: {
                            win.cursorEnsurePending = true;
                            scrollSync.restart();
                        }
                        onFontChanged: backend.documentFontChanged()

                        // The document's own characters, where `text` turns non-breaking
                        // spaces into spaces; read this for text that is written back.
                        function rawText() {
                            return backend.documentText();
                        }

                        // One edit command, so a single undo takes the change back.
                        function replaceText(start, end, replacement) {
                            backend.replaceRange(start, end, replacement);
                        }

                        function replaceSelectionWith(replacement) {
                            EditorMutations.replaceRange(editor, selectionStart, selectionEnd, replacement);
                        }

                        function wrapSelection(marker) {
                            forceActiveFocus();
                            EditorMutations.toggleWrap(editor, marker,
                                                       backend.emphasisSpanAt(cursorPosition, marker));
                        }

                        function insertLink() {
                            forceActiveFocus();
                            var start = selectionStart;
                            var end = selectionEnd;
                            var selected = rawText().slice(start, end);
                            var url = backend.clipboardUrl();
                            var label = selected.length > 0 ? selected : qsTr("link text");
                            var markdown = markdownLink(label, url.length > 0 ? url : "https://");
                            var labelLength = escapeMarkdownLinkText(label).length;
                            if (selected.length === 0) {
                                EditorMutations.replaceRange(editor, start, end, markdown,
                                                             1, 1 + labelLength);
                            } else if (url.length === 0) {
                                EditorMutations.replaceRange(editor, start, end, markdown,
                                                             labelLength + 3,
                                                             markdown.length - 1);
                            } else {
                                EditorMutations.replaceRange(editor, start, end, markdown);
                            }
                        }

                        function smartReturn(softBreak) {
                            if (softBreak) {
                                replaceSelectionWith("\n");
                                return;
                            }
                            var start = selectionStart;
                            var end = selectionEnd;
                            var docText = text;
                            var lineStart = start > 0 ? docText.lastIndexOf("\n", start - 1) + 1 : 0;
                            if (backend.insideFence(start)) {
                                replaceSelectionWith("\n");
                                return;
                            }
                            // Raw, as its indentation is copied onto the next line.
                            var line = rawText().slice(lineStart, start);
                            var match = line.match(/^(\s*)([-+*]|\d+[.)]|>+)\s+(.*)$/);
                            if (match) {
                                if (match[3].length === 0) {
                                    EditorMutations.replaceRange(editor, lineStart, end, "\n");
                                } else {
                                    var marker = match[2];
                                    if (/^\d/.test(marker))
                                        marker = (parseInt(marker) + 1) + marker.slice(-1);
                                    replaceSelectionWith("\n" + match[1] + marker + " ");
                                }
                                return;
                            }
                            // A new paragraph stands apart from the one above it by a
                            // blank line, which is the second break here. A line that
                            // is already blank has nothing to stand apart from, so
                            // that break would only be a gap nobody asked for.
                            // The break lands on what the selection leaves behind, which
                            // is not the caret's line when it was dragged right to left.
                            var head = docText.slice(lineStart, start);
                            var lineEnd = docText.indexOf("\n", end);
                            var rest = lineEnd < 0 ? docText.slice(end)
                                                   : docText.slice(end, lineEnd);
                            if (/^\s*$/.test(head) && /^\s*$/.test(rest)) {
                                replaceSelectionWith("\n");
                                return;
                            }
                            replaceSelectionWith("\n\n");
                        }

                        // Tab nests the list items the caret or selection touches four
                        // spaces deeper, and Shift+Tab lifts them back out by the same
                        // step. Lines that are neither items, their indented
                        // continuations, nor blank, and code fences, leave Tab alone.
                        function indentListItems(outdent) {
                            // "* * *" and "- - -" are rules, not items.
                            var listItem = function(line) {
                                return /^[ \t]*(?:[-+*]|\d+[.)])[ \t]/.test(line)
                                    && !/^ {0,3}([-*])([ \t]*\1){2,}[ \t]*$/.test(line);
                            };
                            // A tab runs to the next four-column stop.
                            var columns = function(line) {
                                return line.match(/^[ \t]*/)[0].split("").reduce(function(column, c) {
                                    return c === "\t" ? column + 4 - column % 4 : column + 1;
                                }, 0);
                            };

                            // A selection that ends at the start of a line leaves it be.
                            // lastIndexOf would read -1 as 0, a newline right there.
                            var docText = text;
                            var start = selectionStart > 0 ? docText.lastIndexOf("\n", selectionStart - 1) + 1 : 0;
                            var end = docText.indexOf("\n", Math.max(start, selectionEnd - 1));
                            if (end < 0)
                                end = docText.length;
                            // A line separator breaks a line on screen as a newline does,
                            // and each line keeps the one it had.
                            var parts = rawText().slice(start, end).split(/(\n|\u2028)/);
                            var lines = parts.filter(function(part, i) { return i % 2 === 0; });
                            // The selection starts at an item and holds only lines that
                            // belong to one: other items, blanks, and indented lines.
                            // A fence indented under an item moves along with it whole;
                            // a selection that starts or ends inside code would split it.
                            var filled = lines.filter(function(line) { return /\S/.test(line); });
                            if (!listItem(filled[0] || "")
                                || filled.some(function(line) { return /^\S/.test(line) && !listItem(line); })
                                || backend.insideFence(start)
                                || backend.insideFence(end))
                                return false;

                            // Every line moves by the same step, so the nesting within
                            // the selection is kept. Four spaces nest under any marker
                            // up to "99.", and Shift+Tab lifts no further than the
                            // shallowest line can go.
                            var step = outdent ? -Math.min.apply(null, [4].concat(filled.map(columns))) : 4;
                            if (step === 0)
                                return true;
                            var moved = lines.map(function(line) {
                                var lead = line.match(/^[ \t]*/)[0];
                                return /\S/.test(line)
                                    ? " ".repeat(columns(line) + step) + line.slice(lead.length)
                                    : line;
                            });
                            var nested = moved.map(function(line, i) {
                                return i > 0 ? parts[2 * i - 1] + line : line;
                            }).join("");
                            var from = Math.max(start, selectionStart + moved[0].length - lines[0].length);
                            // Neither end of the selection leaves its line, even when
                            // the indent it sat in is gone.
                            var lastStart = start + nested.length - moved[moved.length - 1].length;
                            var to = Math.max(from, lastStart, selectionEnd + nested.length - (end - start));
                            var forward = cursorPosition === selectionEnd;
                            replaceText(start, end, nested);
                            select(forward ? from : to, forward ? to : from);
                            return true;
                        }

                        function escapeMarkdownLinkText(linkText) {
                            return linkText.replace(/\\/g, "\\\\")
                                           .replace(/\[/g, "\\[")
                                           .replace(/\]/g, "\\]");
                        }

                        function escapeMarkdownLinkDestination(linkUrl) {
                            return linkUrl.replace(/\\/g, "\\\\")
                                          .replace(/\(/g, "\\(")
                                          .replace(/\)/g, "\\)");
                        }

                        function markdownLink(label, url) {
                            return "[" + escapeMarkdownLinkText(label) + "]("
                                + escapeMarkdownLinkDestination(url) + ")";
                        }

                        function pasteClipboardUrlAsMarkdownLink() {
                            var start = selectionStart;
                            var end = selectionEnd;
                            if (start === end)
                                return false;

                            var url = backend.clipboardUrl();
                            if (url === "")
                                return false;

                            var selected = rawText().slice(start, end);
                            var leading = selected.match(/^\s*/)[0];
                            var trailing = selected.match(/\s*$/)[0];
                            var linkText = selected.slice(leading.length,
                                                          selected.length - trailing.length);
                            if (linkText === "")
                                return false;

                            replaceSelectionWith(leading + markdownLink(linkText, url) + trailing);
                            return true;
                        }

                        function pasteClipboardAsPlainText() {
                            var pastedText = backend.clipboardText();
                            if (pastedText.length > 0)
                                replaceSelectionWith(pastedText);
                        }

                        function moveCursorVisibly(direction) {
                            if (selectionStart !== selectionEnd) {
                                cursorPosition = direction > 0 ? selectionEnd : selectionStart;
                                return;
                            }

                            var pos = backend.cursorPositionStep(cursorPosition, direction);
                            cursorPosition = Math.max(0, Math.min(length, pos));
                        }

                        function movePage(direction, extendSelection) {
                            var pageStep = Math.max(win.editorFontPixelSize,
                                                    editorFlick.height - win.editorFontPixelSize * 2);
                            var rect = cursorRectangle;
                            var targetY = rect.y + rect.height / 2 + direction * pageStep;
                            var target = positionAt(rect.x, Math.max(0, targetY));
                            if (extendSelection)
                                moveCursorSelection(target, TextEdit.SelectCharacters);
                            else
                                cursorPosition = target;
                        }

                        function deleteParagraphBreakBehindCursor() {
                            if (selectionStart !== selectionEnd || cursorPosition < 2)
                                return false;

                            // getText reads just the two characters, where text would
                            // copy the whole document on every Backspace.
                            if (getText(cursorPosition - 2, cursorPosition) !== "\n\n")
                                return false;

                            var start = cursorPosition - 2;
                            var docText = text;
                            var lineEnd = docText.indexOf("\n", cursorPosition);
                            var line = lineEnd < 0 ? docText.slice(cursorPosition)
                                                   : docText.slice(cursorPosition, lineEnd);
                            // Something on the caret's line and the pair above it is a
                            // paragraph break and nothing else, either the one Return
                            // wrote to end a paragraph or the one the writer is now
                            // closing to join what it separates. Both breaks go.
                            if (/^\s*$/.test(line)) {
                                // On a blank line Return writes a single break, so up
                                // here the pair may be that break and one that was
                                // already in the document. Above a blank line Return
                                // writes a single break too, and so wrote neither of
                                // these.
                                var aboveStart = start > 0 ? docText.lastIndexOf("\n", start - 1) + 1 : 0;
                                var above = docText.slice(aboveStart, start);
                                if (/^\s*$/.test(above))
                                    return false;
                                // Past that the two Returns leave the same text and the
                                // same caret, and no reading of either says which was
                                // pressed. What decides instead is that the gap is left
                                // standing: both breaks go only while a blank line of
                                // it survives them. The end of the document below the
                                // caret leaves it none...
                                if (lineEnd < 0)
                                    return false;
                                // ...and so does the next paragraph, which the pair
                                // would otherwise be pulled up against.
                                var belowEnd = docText.indexOf("\n", lineEnd + 1);
                                var below = belowEnd < 0 ? docText.slice(lineEnd + 1)
                                                         : docText.slice(lineEnd + 1, belowEnd);
                                if (!/^\s*$/.test(below))
                                    return false;
                            }

                            remove(start, cursorPosition);
                            cursorPosition = start;
                            return true;
                        }

                        Keys.priority: Keys.BeforeItem
                        Keys.onPressed: function(event) {
                            var pasteKey = (event.key === Qt.Key_V)
                                && (event.modifiers & Qt.ControlModifier)
                                && !(event.modifiers & (Qt.AltModifier | Qt.MetaModifier | Qt.ShiftModifier));
                            var shiftInsert = (event.key === Qt.Key_Insert)
                                && (event.modifiers & Qt.ShiftModifier)
                                && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier));
                            if (pasteKey || shiftInsert) {
                                if (!pasteClipboardUrlAsMarkdownLink())
                                    pasteClipboardAsPlainText();
                                event.accepted = true;
                                return;
                            }

                            var pageKey = event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp;
                            var documentEdgeKey = (event.key === Qt.Key_Home || event.key === Qt.Key_End)
                                && (event.modifiers & Qt.ControlModifier);
                            if (pageKey || documentEdgeKey)
                                editorFlick.flashScrollBar();

                            var returnKey = event.key === Qt.Key_Return || event.key === Qt.Key_Enter;
                            var commandModifier = event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier);
                            if (returnKey && !commandModifier) {
                                smartReturn(event.modifiers & Qt.ShiftModifier);
                                event.accepted = true;
                            } else if (!commandModifier && event.key === Qt.Key_Backspace
                                       && deleteParagraphBreakBehindCursor()) {
                                event.accepted = true;
                            } else if (event.matches(StandardKey.MoveToNextChar)) {
                                moveCursorVisibly(1);
                                event.accepted = true;
                            } else if (event.matches(StandardKey.MoveToPreviousChar)) {
                                moveCursorVisibly(-1);
                                event.accepted = true;
                            } else if (!commandModifier
                                       && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)
                                       && indentListItems(event.key === Qt.Key_Backtab
                                                          || (event.modifiers & Qt.ShiftModifier))) {
                                event.accepted = true;
                            } else if (!commandModifier
                                       && (event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp)) {
                                movePage(event.key === Qt.Key_PageDown ? 1 : -1,
                                         event.modifiers & Qt.ShiftModifier);
                                event.accepted = true;
                            }
                        }

                        onTextChanged: {
                            hoveredLinkUrl = "";
                            if (win.searchUpdating)
                                return;
                            var contentChanged = backend.editorTextChanged();
                            if (win.searchOpen && contentChanged && !win.searchReplacing)
                                win.updateSearch(false);
                        }

                        Text {
                            anchors.left: parent.left
                            anchors.top: parent.top
                            text: "# " + qsTr("Start writing")
                            visible: editor.length === 0 && !editor.activeFocus
                            color: win.mutedColor
                            font.family: editor.font.family
                            font.pixelSize: editor.font.pixelSize
                            font.weight: editor.font.weight
                        }

                        property string hoveredLinkUrl: ""
                        property real linkHoverX: 0
                        property real linkHoverY: 0

                        // positionAt() snaps to the nearest caret, even past the end of a
                        // line, so only count a character the pointer is inside: the one
                        // on either side of that caret, whichever way the text runs.
                        function linkUrlUnder(x, y) {
                            var caret = positionAt(x, y);
                            for (var position = Math.max(0, caret - 1);
                                 position <= caret && position < length; ++position) {
                                var box = positionToRectangle(position);
                                var next = positionToRectangle(position + 1);
                                // A hidden marker has no width; only a line's last
                                // character needs an estimate.
                                var edge = next.y === box.y
                                    ? next.x : box.x + writerFontMetrics.averageCharacterWidth;
                                if (y >= box.y && y < box.y + box.height
                                        && x >= Math.min(box.x, edge) && x < Math.max(box.x, edge))
                                    return backend.linkUrlAt(position);
                            }
                            return "";
                        }

                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.NoButton
                            hoverEnabled: true
                            cursorShape: Qt.IBeamCursor
                            onPositionChanged: function(mouse) {
                                editor.linkHoverX = mouse.x;
                                editor.linkHoverY = mouse.y;
                                editor.hoveredLinkUrl = editor.linkUrlUnder(mouse.x, mouse.y);
                            }
                            onExited: editor.hoveredLinkUrl = ""
                        }

                        ToolTip {
                            visible: editor.hoveredLinkUrl.length > 0
                            x: editor.linkHoverX + 12
                            y: editor.linkHoverY + 20
                            background: Rectangle {
                                radius: 4
                                color: win.panelColor
                            }
                            contentItem: Label {
                                objectName: "linkTooltipText"
                                // A destination is document text; AutoText would render
                                // one that looks like HTML instead of showing it.
                                textFormat: Text.PlainText
                                text: editor.hoveredLinkUrl
                                color: win.textColor
                                font.family: backend.editorFont
                                font.pixelSize: win.scaledSize(12)
                                elide: Text.ElideMiddle
                            }
                            width: Math.min(implicitWidth, win.width - 32)
                        }

                        Component.onCompleted: {
                            backend.attachDocument(textDocument);
                        }
                    }
                }
            }

            Item {
                id: previewPane
                objectName: "previewPane"
                visible: win.viewMode !== "source"
                onWidthChanged: scrollSync.restart()
                SplitView.minimumWidth: win.viewMode === "split"
                    ? Math.min(win.scaledSize(220), documentSplit.usableWidth / 2) : 0
                SplitView.fillWidth: true

                DocumentViewport {
                    id: previewFlick
                    objectName: "previewViewport"
                    anchors.fill: parent
                    textScale: win.textScale
                    contentWidth: Math.max(width, renderedPreview.x + renderedPreview.contentWidth + win.scaledSize(12))
                    contentHeight: Math.max(height, renderedPreview.y + renderedPreview.contentHeight + 220)
                    onContentYChanged: win.trackScroll(previewFlick)
                    onScrollNavigated: win.trackScroll(previewFlick, true)
                    onZoomStep: function(direction) {
                        if (direction > 0) backend.increaseTextSize();
                        else backend.decreaseTextSize();
                    }
                    onContentHeightChanged: scrollSync.restart()
                    onHeightChanged: scrollSync.restart()
                    ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded }

                    TextEdit {
                        id: renderedPreview
                        objectName: "renderedPreview"
                        x: Math.round((previewFlick.width - width) / 2)
                        y: editor.y
                        width: win.pageWidth(previewFlick.width)
                        height: Math.max(previewFlick.height - y - 96, contentHeight + 20)
                        text: ""
                        textFormat: TextEdit.MarkdownText
                        baseUrl: ""
                        readOnly: true
                        selectByMouse: true
                        selectByKeyboard: true
                        persistentSelection: true
                        wrapMode: TextEdit.Wrap
                        color: win.textColor
                        selectionColor: win.selectionFill
                        selectedTextColor: win.selectionTextColor
                        font.family: backend.editorFont
                        font.pixelSize: win.editorFontPixelSize
                        renderType: editor.renderType
                        onFontChanged: previewUpdate.restart()
                        onLinkActivated: function(link) { backend.openExternalUrl(link); }
                        Accessible.name: qsTr("Markdown preview")
                    }
                }
            }
            Component.onCompleted: restoreSplitWidth()
        }

        ViewModeSelector {
            id: modeToggle
            objectName: "modeToggle"
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: win.scaledSize(4)
            textScale: win.textScale
            mode: win.viewMode
            textColor: win.mutedColor
            accentColor: backend.themeAccent
            tooltipColor: win.panelColor
            tooltipTextColor: win.textColor
            onModeChosen: function(mode) {
                backend.viewMode = mode;
                Qt.callLater(function() {
                    if (!win.searchOpen) win.focusDocument();
                });
            }
        }

        Row {
            id: footerStatus
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.leftMargin: 12
            anchors.bottomMargin: 10
            spacing: win.scaledSize(12)

            // Brighter while there are unsaved changes.
            FooterIconButton {
                objectName: "saveButton"
                iconName: "save"
                size: win.scaledSize(16)
                iconColor: backend.modified ? win.textColor : win.mutedColor
                opacity: backend.modified ? 0.9 : 0.55
                tooltip: qsTr("Save")
                tooltipColor: win.panelColor
                tooltipTextColor: win.textColor
                onClicked: session.requestSave()
            }

            FooterIconButton {
                objectName: "openButton"
                iconName: "open"
                size: win.scaledSize(16)
                iconColor: win.mutedColor
                opacity: 0.55
                tooltip: qsTr("Open")
                tooltipColor: win.panelColor
                tooltipTextColor: win.textColor
                onClicked: backend.openDialog()
            }

            FooterIconButton {
                id: fontButton
                objectName: "fontButton"
                iconName: "font"
                size: win.scaledSize(16)
                iconColor: win.mutedColor
                opacity: 0.55
                // Its tooltip would sit on the list it just opened.
                tooltip: fontPicker.opened ? "" : qsTr("Font")
                tooltipColor: win.panelColor
                tooltipTextColor: win.textColor
                onClicked: fontPicker.opened ? fontPicker.close() : fontPicker.open()
            }

            Label {
                text: backend.status
                color: win.mutedColor
                opacity: 0.55
                font.family: "IBM Plex Mono"
                font.pixelSize: win.scaledSize(11)
                visible: text !== ""
                elide: Text.ElideRight
                width: Math.max(0, Math.min(360, win.width / 2 - modeToggle.width / 2 - 24 - x))
                anchors.verticalCenter: parent.verticalCenter
            }
        }

        FontPicker {
            id: fontPicker
            objectName: "fontPicker"
            // Parented to its button, so a press on the button is not a press
            // outside that closes it only for the click to open it again.
            parent: fontButton
            // A popup is not mirrored with its parent, so it opens towards the
            // window's middle from the footer's end it sits at.
            x: Qt.application.layoutDirection === Qt.RightToLeft ? fontButton.width - width + 8 : -8
            y: -height - 10
            width: win.scaledSize(320)
            maximumHeight: Math.min(win.scaledSize(440), win.height - 80)
            fonts: backend.availableFonts
            currentFont: backend.editorFont
            defaultFont: "IBM Plex Mono"
            textScale: win.textScale
            panelColor: win.panelColor
            textColor: win.textColor
            mutedColor: win.mutedColor
            highlightColor: backend.themeAccent
            onFontChosen: function(family) { backend.editorFont = family; }
            onClosed: win.focusDocument()
        }

        Label {
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.rightMargin: 12
            anchors.bottomMargin: 10
            text: qsTr("%n Words", "", backend.wordCount)
            color: win.mutedColor
            opacity: 0.75
            font.family: "IBM Plex Mono"
            font.pixelSize: win.scaledSize(11)
        }

        Pane {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.topMargin: 12
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            height: win.scaledSize(win.replaceOpen ? 104 : 56)
            visible: win.searchOpen
            z: 10
            leftPadding: 16
            rightPadding: 8
            topPadding: 0
            bottomPadding: 0
            Material.elevation: 8
            // Reaches here from either field or the buttons beside them.
            Keys.onEscapePressed: function(event) {
                win.closeSearch();
                event.accepted = true;
            }

            background: Rectangle {
                radius: 9
                color: win.panelColor
            }

            RowLayout {
                anchors.fill: parent
                spacing: 8

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    TextInput {
                        id: searchField
                        objectName: "searchField"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        height: win.replaceOpen ? parent.height / 2 : parent.height
                        verticalAlignment: TextInput.AlignVCenter
                        selectByMouse: true
                        activeFocusOnTab: true
                        color: win.textColor
                        selectionColor: win.selectionFill
                        selectedTextColor: win.selectionTextColor
                        font.pixelSize: win.scaledSize(17)
                        clip: true
                        onTextChanged: searchDelay.restart()
                        Keys.onReturnPressed: function(event) {
                            win.moveSearch((event.modifiers & Qt.ShiftModifier) ? -1 : 1);
                            event.accepted = true;
                        }
                    }

                    TextInput {
                        id: replaceField
                        objectName: "replaceField"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: parent.height / 2
                        visible: win.replaceOpen
                        verticalAlignment: TextInput.AlignVCenter
                        selectByMouse: true
                        activeFocusOnTab: true
                        clip: true
                        color: win.textColor
                        selectionColor: win.selectionFill
                        selectedTextColor: win.selectionTextColor
                        font.pixelSize: win.scaledSize(17)
                        Keys.onReturnPressed: replaceCurrentButton.clicked()
                    }

                    Label {
                        anchors.verticalCenter: replaceField.verticalCenter
                        text: qsTr("Replace with")
                        visible: win.replaceOpen && replaceField.text.length === 0
                        color: win.mutedColor
                        font.pixelSize: win.scaledSize(17)
                    }

                    Label {
                        anchors.verticalCenter: searchField.verticalCenter
                        text: qsTr("Find")
                        visible: searchField.text.length === 0
                        color: win.mutedColor
                        font.pixelSize: win.scaledSize(17)
                    }
                }

                Label {
                    Layout.preferredWidth: win.scaledSize(58)
                    Layout.fillHeight: true
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: win.searchMatches.length === 0
                        ? "0/0"
                        : (win.searchMatchIndex + 1) + "/" + win.searchMatches.length
                    color: win.darkMode ? win.textColor : "#62635f"
                    font.pixelSize: win.scaledSize(16)
                }

                Button {
                    id: replaceCurrentButton
                    objectName: "replaceCurrentButton"
                    visible: win.replaceOpen
                    text: qsTr("Replace")
                    onClicked: {
                        win.flushSearch();
                        if (win.searchMatchIndex < 0) return;
                        var start = win.searchMatches[win.searchMatchIndex];
                        var inserted;
                        win.searchReplacing = true;
                        try {
                            inserted = EditorMutations.replaceRange(editor, start,
                                                                    start + searchField.text.length,
                                                                    replaceField.text);
                        } finally {
                            win.searchReplacing = false;
                        }
                        // Carry on past what was just written, so a replacement
                        // the query also matches is not found again.
                        win.searchMatches = backend.searchMatches(searchField.text);
                        win.searchMatchIndex = win.matchAtOrAfter(start + inserted.length);
                        win.showSearchMatch(true);
                    }
                }

                Button {
                    objectName: "replaceAllButton"
                    visible: win.replaceOpen
                    text: qsTr("All")
                    onClicked: {
                        win.flushSearch();
                        var query = searchField.text;
                        if (query.length === 0 || win.searchMatches.length === 0) return;
                        win.searchReplacing = true;
                        try {
                            backend.replaceAll(query, replaceField.text);
                            editor.deselect();
                        } finally {
                            win.searchReplacing = false;
                        }
                        win.updateSearch(false);
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 34
                    color: win.darkMode ? "#6f6f62" : "#d5d56e"
                }

                SearchIconButton {
                    iconName: "up"
                    iconColor: win.darkMode ? win.textColor : "#62635f"
                    onClicked: win.moveSearch(-1)
                }

                SearchIconButton {
                    iconName: "down"
                    iconColor: win.darkMode ? win.textColor : "#62635f"
                    onClicked: win.moveSearch(1)
                }

                SearchIconButton {
                    iconName: "close"
                    iconColor: win.darkMode ? win.textColor : "#62635f"
                    onClicked: win.closeSearch()
                }
            }
        }
    }

    Component.onCompleted: {
        var geometry = backend.windowGeometry();
        if (geometry.x >= 0) x = geometry.x;
        if (geometry.y >= 0) y = geometry.y;
        width = geometry.width;
        height = geometry.height;
        if (geometry.maximized) showMaximized();
        previewUpdate.restart();
        Qt.callLater(win.focusDocument);
    }

    Component.onDestruction: {
        if (lastWindowVisibility !== Window.FullScreen)
            backend.saveWindowGeometry(x, y, width, height, lastWindowVisibility === Window.Maximized);
    }
}
