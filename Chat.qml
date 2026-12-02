import Quickshell
import Quickshell.Wayland
import QtQuick
import qs.Commons
import qs.Ui
import "Strings.js" as Strings

// The chat overlay: a summoned card holding one running conversation with the
// Home Assistant Assist agent. The layer-shell window and its exclusive
// keyboard focus follow the first-party emoji picker; the card itself sits in
// the top-right corner over an undimmed screen, because you usually summon it
// to ask about whatever you are already looking at.
Item {
  id: root

  // Injected by the shell's panel loader.
  property var shell: null
  property var manifest: null
  property var service: null

  readonly property string pluginId: (manifest && manifest.id) || "io.github.hoornet.nives"
  readonly property var svc: root.service
    || (root.shell && typeof root.shell.serviceFor === "function"
        ? root.shell.serviceFor(root.pluginId) : null)

  property bool opened: false
  property bool settingsOpen: false

  // Agent chosen in the settings pane but not yet saved. Seeded from the
  // service each time settings opens so cancelling changes nothing.
  property string pickedAgent: ""
  property string pickedStt: ""
  property var pickedAutoSend: []
  property string pickedMic: ""
  property var pickedTts: ({})
  property bool spokenInput: false

  // Shares the [menu] surface tokens — themes that style the menu also style
  // this card.
  property color background: Color.menu.background
  property color foreground: Color.menu.text
  property color border: Color.menu.border
  property var borderSpec: Border.surfaceSpec("menu", "border", border, Math.max(1, Style.space(2)))
  property color bubbleBackground: Color.menu.selectedBackground
  property color accent: Color.menu.selectedText
  readonly property int cornerRadius: Style.cornerRadius
  property string fontFamily: Style.font.menuFamily
  property int contentMargin: Style.spacing.panelPadding
  property int contentSpacing: Style.spacing.md
  // A companion, not a modal: the card sits under the bar in the top-right
  // corner and the screen behind it is left undimmed, so whatever you were
  // reading when you summoned Nives is still readable while you ask about it.
  property int cardWidth: Style.space(420)
  property int cardHeight: Style.space(620)
  readonly property int topInset: Style.bar.sizeHorizontal + Style.gapsOut * 2
  readonly property int sideInset: Style.gapsOut * 2

  // Every visible word follows the language chip, not the other way round.
  readonly property string uiLang: root.svc ? root.svc.activeLanguage : "en"

  readonly property string micHint: {
    if (!root.svc) return Strings.t(root.uiLang, "inputPlaceholder")
    if (root.svc.recording) return Strings.t(root.uiLang, "listening")
    if (root.svc.transcribing) return Strings.t(root.uiLang, "transcribing")
    if (root.svc.busy) return Strings.t(root.uiLang, "waiting")
    if (root.svc.listenError) return root.svc.listenError
    // Voice switched itself off for a reason the user cannot otherwise see.
    if (root.svc.runtimeProblem) return root.svc.runtimeProblem
    return Strings.t(root.uiLang, "inputPlaceholder")
  }

  // A refused endpoint outranks every other status: nothing else about the
  // connection matters while we are declining to use it, and "not configured"
  // would send someone back to re-type an address that is already correct.
  readonly property string statusText: !root.svc ? Strings.t(root.uiLang, "serviceMissing")
    : root.svc.endpointProblem ? root.svc.endpointProblem
    : root.svc.phase === "ready" ? Strings.t(root.uiLang, "connected")
    : root.svc.phase === "connecting" ? Strings.t(root.uiLang, "connecting")
    : root.svc.phase === "error" ? root.svc.lastError
    : Strings.t(root.uiLang, "notConfigured")

  function open(payloadJson) {
    root.opened = true
    // `summon <id> '{"settings":true}'` lands straight in settings, so a menu
    // entry or keybind can go there without a detour through the chat.
    var payload = {}
    try { payload = JSON.parse(payloadJson || "{}") || {} } catch (e) {}
    if (payload.settings) root.settingsOpen = true
    if (root.svc && !root.svc.configured) root.settingsOpen = true
    if (root.svc) { root.pickedAgent = root.svc.agentId; root.pickedStt = root.svc.sttEntity; root.pickedAutoSend = root.svc.autoSendLanguages.slice(); root.pickedMic = root.svc.micSource; root.pickedTts = JSON.parse(JSON.stringify(root.svc.ttsEntities)) }
    root.focusInput()
  }

  function close() {
    root.opened = false
  }

  // Escape steps back one level: out of settings first, then out of the panel.
  function stepBack() {
    if (root.svc && root.svc.speaking) {
      root.svc.stopSpeaking()
      return
    }
    if (root.settingsOpen) {
      root.settingsOpen = false
      root.focusInput()
      return
    }
    root.dismiss()
  }

  function dismiss() {
    root.opened = false
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide(root.pluginId)
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  function focusInput() {
    Qt.callLater(function() {
      if (root.settingsOpen) urlField.forceActiveFocus()
      else input.forceActiveFocus()
    })
  }

  // Whether speech sends itself is decided per language, because the answer
  // differs per language: where transcription is reliable, an approval step is
  // pure friction; where it is not, sending a garbled sentence only spends a
  // round-trip being misunderstood. Either way the words land in the box.
  Connections {
    target: root.svc
    ignoreUnknownSignals: true
    function onTranscribed(text) {
      input.text = text
      root.spokenInput = true
      if (root.svc && root.svc.autoSendActive) root.sendCurrent()
      root.focusInput()
    }
  }

  function sendCurrent() {
    if (!root.svc) return
    var line = input.text
    root.svc.pendingSpeak = root.spokenInput
    root.spokenInput = false
    if (root.svc.send(line)) {
      input.text = ""
      transcriptView.positionViewAtEnd()
    }
  }

  function saveSettings() {
    if (!root.svc) return
    var langs = []
    var parts = langField.text.split(",")
    for (var i = 0; i < parts.length; i++) {
      var code = parts[i].trim()
      if (code) langs.push(code)
    }
    root.svc.applyConfig({
      baseUrl: urlField.text.trim(),
      agentId: root.pickedAgent,
      sttEntity: root.pickedStt,
      autoSendLanguages: root.pickedAutoSend,
      micSource: root.pickedMic,
      ttsEntities: root.pickedTts,
      languages: langs.length ? langs : ["en"]
    })
    // A language that just disappeared from the list must not stay selected.
    if (root.svc.languages.indexOf(root.svc.activeLanguage) < 0)
      root.svc.language = root.svc.languages[0]
    var token = tokenField.text.trim()
    if (token) {
      // applyConfig above may have changed baseUrl; store against the fresh one.
      root.svc.storeToken(token)
      tokenField.text = ""
    }
    root.settingsOpen = false
    root.focusInput()
  }

  // The window IS the card: a surface only as big as the panel, tucked under
  // the bar on the right. Anything outside it belongs to whatever you were
  // already doing, which is the whole point of the corner placement.
  PanelWindow {
    id: panel
    visible: root.opened
    anchors { top: true; right: true }
    margins { top: root.topInset; right: root.sideInset }
    implicitWidth: root.cardWidth
    implicitHeight: root.cardHeight
    color: "transparent"
    WlrLayershell.namespace: "nives-chat"
    WlrLayershell.layer: WlrLayer.Overlay
    // OnDemand, never Exclusive. An exclusive layer surface swallows every
    // compositor keybind while it is up — workspace switching included — which
    // is defensible for a fullscreen modal and indefensible for a small panel
    // in the corner that looks like it is minding its own business.
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    exclusionMode: ExclusionMode.Ignore

    BorderSurface {
      id: card
      anchors.fill: parent
      radius: root.cornerRadius
      color: root.background
      borderSpec: root.borderSpec
      padding: root.contentMargin

      Column {
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        spacing: root.contentSpacing

        // --- header -------------------------------------------------------
        Item {
          id: header
          width: parent.width
          height: Math.max(Style.space(30), Style.font.title + Style.spacing.controlPaddingY * 2)

          Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.spacing.md

            Text {
              text: "\udb81\udf17"
              color: root.accent
              font.family: Style.font.family
              font.pixelSize: Style.font.title
              anchors.verticalCenter: parent.verticalCenter
            }

            Text {
              text: "Nives"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              anchors.verticalCenter: parent.verticalCenter
            }

            Text {
              text: root.statusText
              color: root.svc && root.svc.phase === "error" ? root.accent : root.foreground
              opacity: 0.55
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              anchors.verticalCenter: parent.verticalCenter
              elide: Text.ElideRight
              width: Math.min(implicitWidth, card.width * 0.32)
            }

            // Only present while she is talking, because a control that does
            // nothing most of the time teaches you to ignore it.
            Rectangle {
              width: stopLabel.implicitWidth + Style.spacing.controlPaddingX * 1.6
              height: header.height - Style.space(8)
              radius: root.cornerRadius
              anchors.verticalCenter: parent.verticalCenter
              visible: root.svc && root.svc.speaking
              color: stopArea.containsMouse ? root.accent : root.bubbleBackground

              Text {
                id: stopLabel
                anchors.centerIn: parent
                text: "\u25a0 " + Strings.t(root.uiLang, "stopSpeaking")
                color: stopArea.containsMouse ? root.background : root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
              }

              MouseArea {
                id: stopArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: if (root.svc) root.svc.stopSpeaking()
              }
            }

            // Which language this conversation is in — the one thing you
            // otherwise have to guess at in a bilingual house. Click to switch;
            // it is sent with every message rather than left to inference.
            Rectangle {
              width: langLabel.implicitWidth + Style.spacing.controlPaddingX * 1.6
              height: header.height - Style.space(8)
              radius: root.cornerRadius
              anchors.verticalCenter: parent.verticalCenter
              color: langArea.containsMouse ? root.accent : root.bubbleBackground
              visible: root.svc && root.svc.languages.length > 1

              Text {
                id: langLabel
                anchors.centerIn: parent
                text: root.svc ? root.svc.activeLanguage.toUpperCase() : ""
                color: langArea.containsMouse ? root.background : root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
              }

              MouseArea {
                id: langArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  if (root.svc) root.svc.cycleLanguage()
                  root.focusInput()
                }
              }
            }
          }

          Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.spacing.sm

            Rectangle {
              width: newChatLabel.implicitWidth + Style.spacing.controlPaddingX * 2
              height: header.height - Style.space(4)
              radius: root.cornerRadius
              color: newChatArea.containsMouse ? root.bubbleBackground : "transparent"
              anchors.verticalCenter: parent.verticalCenter

              Text {
                id: newChatLabel
                anchors.centerIn: parent
                text: Strings.t(root.uiLang, "newChat")
                color: root.foreground
                opacity: 0.8
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
              }

              MouseArea {
                id: newChatArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  if (root.svc) root.svc.newConversation()
                  // Always returns to the conversation. Starting a new chat
                  // while the settings pane is up used to change nothing you
                  // could see, leaving the button you arrived by as the only
                  // way back.
                  root.settingsOpen = false
                  root.focusInput()
                }
              }
            }

            Rectangle {
              width: gearLabel.implicitWidth + Style.spacing.controlPaddingX * 2
              height: header.height - Style.space(4)
              radius: root.cornerRadius
              color: root.settingsOpen || gearArea.containsMouse ? root.bubbleBackground : "transparent"
              anchors.verticalCenter: parent.verticalCenter

              Text {
                id: gearLabel
                anchors.centerIn: parent
                text: root.settingsOpen ? Strings.t(root.uiLang, "backToChat")
                                        : Strings.t(root.uiLang, "settings")
                color: root.foreground
                opacity: 0.8
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
              }

              MouseArea {
                id: gearArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  if (!root.settingsOpen && root.svc) { root.pickedAgent = root.svc.agentId; root.pickedStt = root.svc.sttEntity; root.pickedAutoSend = root.svc.autoSendLanguages.slice(); root.pickedMic = root.svc.micSource; root.pickedTts = JSON.parse(JSON.stringify(root.svc.ttsEntities)) }
                  root.settingsOpen = !root.settingsOpen
                  root.focusInput()
                }
              }
            }
          }
        }

        // --- body ---------------------------------------------------------
        Item {
          width: parent.width
          height: parent.height - header.height - root.contentSpacing

          // Settings pane
          // The pane outgrew the panel once voices were added, so it scrolls.
          Flickable {
            anchors.fill: parent
            visible: root.settingsOpen
            contentHeight: settingsCol.height
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            flickDeceleration: 4000
            Column {
              id: settingsCol
            width: parent.width
              spacing: root.contentSpacing

              Text {
                text: Strings.t(root.uiLang, "addressLabel")
                color: root.foreground
                opacity: 0.7
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                width: parent.width
                wrapMode: Text.Wrap
              }

              GuardedTextField {
                id: urlField
                width: parent.width
                text: root.svc ? String(root.svc.config.baseUrl || "") : ""
                placeholderText: Strings.t(root.uiLang, "addressPlaceholder")
                onAccepted: agentField.forceActiveFocus()
                Keys.onEscapePressed: root.stepBack()
              }

              Text {
                text: Strings.t(root.uiLang, "tokenLabel")
                color: root.foreground
                opacity: 0.7
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                width: parent.width
                wrapMode: Text.Wrap
              }

              GuardedTextField {
                id: tokenField
                width: parent.width
                password: true
                placeholderText: root.svc && root.svc.token ? Strings.t(root.uiLang, "tokenStored") : Strings.t(root.uiLang, "tokenPlaceholder")
                onAccepted: root.saveSettings()
                Keys.onEscapePressed: root.stepBack()
              }

              Text {
                text: Strings.t(root.uiLang, "agentLabel")
                color: root.foreground
                opacity: 0.7
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                width: parent.width
                wrapMode: Text.Wrap
              }

              // Picking from what the house actually offers, rather than typing
              // an entity id. Leaving it on "Default" is how you end up talking
              // to Home Assistant's built-in intent matcher — which answers
              // "sorry, I couldn't understand" to anything conversational.
              Flow {
                width: parent.width
                spacing: Style.spacing.sm
                visible: root.svc && root.svc.agents.length > 0

                Repeater {
                  model: root.svc ? root.svc.agents : []

                  Rectangle {
                    required property var modelData
                    readonly property bool picked: root.pickedAgent === modelData.id

                    width: chipText.implicitWidth + Style.spacing.controlPaddingX
                    height: Style.space(22)
                    radius: root.cornerRadius
                    color: picked ? root.accent : (chipArea.containsMouse ? root.bubbleBackground : "transparent")
                    border.width: picked ? 0 : 1
                    border.color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.25)

                    Text {
                      id: chipText
                      anchors.centerIn: parent
                      text: modelData.name
                      color: parent.picked ? root.background : root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                    }

                    MouseArea {
                      id: chipArea
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.pickedAgent = modelData.id
                    }
                  }
                }
              }

              Text {
                text: root.svc && root.svc.agents.length > 0
                  ? "" : Strings.t(root.uiLang, "agentEmpty")
                visible: text !== ""
                color: root.foreground
                opacity: 0.5
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                wrapMode: Text.Wrap
                width: parent.width
              }

              Text {
                text: Strings.t(root.uiLang, "sttLabel")
                color: root.foreground
                opacity: 0.7
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                width: parent.width
                wrapMode: Text.Wrap
              }

              Flow {
                width: parent.width
                spacing: Style.spacing.sm
                visible: root.svc && root.svc.sttEngines.length > 0

                Repeater {
                  model: root.svc ? [{id: "", name: Strings.t(root.uiLang, "sttOff")}].concat(root.svc.sttEngines) : []

                  Rectangle {
                    required property var modelData
                    readonly property bool picked: root.pickedStt === modelData.id

                    width: sttChipText.implicitWidth + Style.spacing.controlPaddingX
                    height: Style.space(22)
                    radius: root.cornerRadius
                    color: picked ? root.accent : (sttChipArea.containsMouse ? root.bubbleBackground : "transparent")
                    border.width: picked ? 0 : 1
                    border.color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.25)

                    Text {
                      id: sttChipText
                      anchors.centerIn: parent
                      text: modelData.name
                      color: parent.picked ? root.background : root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                    }

                    MouseArea {
                      id: sttChipArea
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.pickedStt = modelData.id
                    }
                  }
                }
              }

              Text {
                text: Strings.t(root.uiLang, "ttsLabel")
                color: root.foreground
                opacity: 0.7
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                width: parent.width
                wrapMode: Text.Wrap
              }

              Repeater {
                model: root.svc ? root.svc.languages : []

                Column {
                  id: langRow
                  required property var modelData
                  width: parent.width
                  spacing: Style.spacing.sm

                  Text {
                    text: langRow.modelData.toUpperCase()
                    color: root.foreground
                    opacity: 0.5
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                  }

                  Flow {
                    width: parent.width
                    spacing: Style.spacing.sm

                    Repeater {
                      model: root.svc
                        ? [{id: "", name: Strings.t(root.uiLang, "sttOff")}].concat(root.svc.ttsEngines)
                        : []

                      Rectangle {
                        required property var modelData
                        readonly property string lang: langRow.modelData
                        readonly property bool picked:
                          String(root.pickedTts[lang] || "") === modelData.id

                        width: ttsChipText.implicitWidth + Style.spacing.controlPaddingX
                        height: Style.space(22)
                        radius: root.cornerRadius
                        color: picked ? root.accent : (ttsChipArea.containsMouse ? root.bubbleBackground : "transparent")
                        border.width: picked ? 0 : 1
                        border.color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.25)

                        Text {
                          id: ttsChipText
                          anchors.centerIn: parent
                          text: modelData.name
                          color: parent.picked ? root.background : root.foreground
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.bodySmall
                        }

                        MouseArea {
                          id: ttsChipArea
                          anchors.fill: parent
                          hoverEnabled: true
                          cursorShape: Qt.PointingHandCursor
                          onClicked: {
                            var next = JSON.parse(JSON.stringify(root.pickedTts))
                            if (modelData.id) next[langRow.modelData] = modelData.id
                            else delete next[langRow.modelData]
                            root.pickedTts = next
                          }
                        }
                      }
                    }
                  }
                }
              }

              Text {
                text: Strings.t(root.uiLang, "micLabel")
                color: root.foreground
                opacity: 0.7
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                width: parent.width
                wrapMode: Text.Wrap
              }

              Flow {
                width: parent.width
                spacing: Style.spacing.sm
                visible: root.svc && root.svc.micSources.length > 0

                Repeater {
                  model: root.svc
                    ? [{id: "", name: Strings.t(root.uiLang, "micDefault")}].concat(root.svc.micSources)
                    : []

                  Rectangle {
                    required property var modelData
                    readonly property bool picked: root.pickedMic === modelData.id

                    width: micChipText.implicitWidth + Style.spacing.controlPaddingX
                    height: Style.space(22)
                    radius: root.cornerRadius
                    color: picked ? root.accent : (micChipArea.containsMouse ? root.bubbleBackground : "transparent")
                    border.width: picked ? 0 : 1
                    border.color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.25)

                    Text {
                      id: micChipText
                      anchors.centerIn: parent
                      text: modelData.name
                      color: parent.picked ? root.background : root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                    }

                    MouseArea {
                      id: micChipArea
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.pickedMic = modelData.id
                    }
                  }
                }
              }

              Text {
                text: Strings.t(root.uiLang, "autoSendLabel")
                color: root.foreground
                opacity: 0.7
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                width: parent.width
                wrapMode: Text.Wrap
              }

              Flow {
                width: parent.width
                spacing: Style.spacing.sm

                Repeater {
                  model: root.svc ? root.svc.languages : []

                  Rectangle {
                    required property var modelData
                    readonly property bool picked: {
                      var list = root.pickedAutoSend || []
                      for (var i = 0; i < list.length; i++)
                        if (String(list[i]) === String(modelData)) return true
                      return false
                    }

                    width: autoChipText.implicitWidth + Style.spacing.controlPaddingX
                    height: Style.space(22)
                    radius: root.cornerRadius
                    color: picked ? root.accent : (autoChipArea.containsMouse ? root.bubbleBackground : "transparent")
                    border.width: picked ? 0 : 1
                    border.color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.25)

                    Text {
                      id: autoChipText
                      anchors.centerIn: parent
                      text: modelData.toUpperCase()
                      color: parent.picked ? root.background : root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                    }

                    MouseArea {
                      id: autoChipArea
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: {
                        var next = root.pickedAutoSend.slice()
                        var at = next.indexOf(modelData)
                        if (at >= 0) next.splice(at, 1)
                        else next.push(modelData)
                        root.pickedAutoSend = next
                      }
                    }
                  }
                }
              }

              Text {
                text: Strings.t(root.uiLang, "languagesLabel")
                color: root.foreground
                opacity: 0.7
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                width: parent.width
                wrapMode: Text.Wrap
              }

              GuardedTextField {
                id: langField
                width: parent.width
                text: root.svc ? root.svc.languages.join(", ") : ""
                placeholderText: "en, sl"
                onAccepted: root.saveSettings()
                Keys.onEscapePressed: root.stepBack()
              }

              Item { width: 1; height: Style.spacing.md }

              Rectangle {
                width: saveLabel.implicitWidth + Style.spacing.controlPaddingX * 1.5
                height: Style.space(26)
                radius: root.cornerRadius
                color: saveArea.containsMouse ? root.accent : root.bubbleBackground

                Text {
                  id: saveLabel
                  anchors.centerIn: parent
                  text: Strings.t(root.uiLang, "save")
                  color: saveArea.containsMouse ? root.background : root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                }

                MouseArea {
                  id: saveArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.saveSettings()
                }
              }
            }
          }

          // Chat pane
          Column {
            anchors.fill: parent
            spacing: root.contentSpacing
            visible: !root.settingsOpen

            ListView {
              id: transcriptView
              width: parent.width
              height: parent.height - inputRow.height - root.contentSpacing
              model: root.svc ? root.svc.transcript : null
              clip: true
              spacing: Style.spacing.sm
              boundsBehavior: Flickable.StopAtBounds
              onCountChanged: Qt.callLater(function() { transcriptView.positionViewAtEnd() })

              delegate: Item {
                id: row

                required property int index
                required property string role
                required property string text
                required property bool pending
                required property bool error

                readonly property bool isUser: role === "user"

                width: transcriptView.width
                height: bubble.height + Style.space(2)

                Rectangle {
                  id: bubble
                  width: bubbleText.width + Style.spacing.controlPaddingX * 2
                  height: bubbleText.implicitHeight + Style.spacing.controlPaddingY * 2
                  radius: root.cornerRadius
                  color: row.isUser ? root.bubbleBackground : "transparent"
                  anchors.right: row.isUser ? parent.right : undefined
                  anchors.left: row.isUser ? undefined : parent.left

                  Text {
                    id: bubbleText
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, transcriptView.width * 0.82 - Style.spacing.controlPaddingX * 2)
                    text: row.pending ? "…" : row.text
                    color: row.error ? root.accent : root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText

                    opacity: row.pending ? 0.5 : (row.isUser ? 1 : 0.92)
                  }
                }
              }

              Column {
                anchors.centerIn: parent
                spacing: Style.space(8)
                visible: transcriptView.count === 0
                width: parent.width

                Text {
                  text: "\udb81\udf17"
                  color: root.accent
                  opacity: 0.7
                  font.family: Style.font.family
                  font.pixelSize: Style.font.displayLarge
                  horizontalAlignment: Text.AlignHCenter
                  width: parent.width
                }

                Text {
                  text: root.svc && root.svc.ready
                    ? Strings.t(root.uiLang, "emptyPrompt") + "\n"
                      + Strings.f(root.uiLang, "emptyAnswering", root.svc.agentName,
                                  root.svc.activeLanguage.toUpperCase())
                    : Strings.t(root.uiLang, "emptyConnect")
                  color: root.foreground
                  opacity: 0.6
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.title
                  horizontalAlignment: Text.AlignHCenter
                  width: parent.width
                  wrapMode: Text.Wrap
                }
              }
            }

            Item {
              id: inputRow
              width: parent.width
              height: Math.max(Style.space(36), input.implicitHeight)

              GuardedTextField {
                id: input
                anchors.left: micButton.visible ? micButton.right : parent.left
                anchors.leftMargin: micButton.visible ? Style.spacing.sm : 0
                anchors.right: sendButton.left
                anchors.rightMargin: Style.spacing.sm
                anchors.verticalCenter: parent.verticalCenter
                placeholderText: root.micHint
                enabled: !(root.svc && (root.svc.busy || root.svc.recording || root.svc.transcribing))
                onAccepted: root.sendCurrent()
                onTextEdited: root.spokenInput = false
                Keys.onEscapePressed: root.stepBack()
              }

              // Speak instead of typing. Home Assistant transcribes, so what
              // comes back lands in the box for you to read before it is sent —
              // which is also the only honest way to judge how well your
              // language is being heard.
              Rectangle {
                id: micButton
                width: Style.space(40)
                height: input.height
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                radius: root.cornerRadius
                visible: root.svc && root.svc.canListen
                color: (root.svc && root.svc.recording) ? root.accent
                     : (micArea.containsMouse ? root.accent : root.bubbleBackground)

                Text {
                  anchors.centerIn: parent
                  text: (root.svc && root.svc.transcribing) ? "…" : "🎙"
                  color: (root.svc && root.svc.recording) || micArea.containsMouse
                    ? root.background : root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                }

                SequentialAnimation on opacity {
                  running: root.svc && root.svc.recording
                  loops: Animation.Infinite
                  NumberAnimation { from: 1.0; to: 0.45; duration: 600 }
                  NumberAnimation { from: 0.45; to: 1.0; duration: 600 }
                }

                MouseArea {
                  id: micArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (!root.svc) return
                    if (root.svc.speaking) root.svc.stopSpeaking()
                    if (root.svc.recording) root.svc.stopListening()
                    else if (!root.svc.transcribing) root.svc.startListening()
                  }
                }
              }

              Rectangle {
                id: sendButton
                width: Style.space(40)
                height: input.height
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                radius: root.cornerRadius
                color: sendArea.containsMouse ? root.accent : root.bubbleBackground

                Text {
                  anchors.centerIn: parent
                  text: "➤"
                  color: sendArea.containsMouse ? root.background : root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                }

                MouseArea {
                  id: sendArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.sendCurrent()
                }
              }
            }
          }
        }
      }
    }
  }
}
