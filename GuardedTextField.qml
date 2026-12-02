import QtQuick
import QtQuick.Controls
import Quickshell.Io
import qs.Ui

// The kit's TextField, with every paste routed outside the shell.
//
// Qt reads the clipboard on the shell's GUI thread, and its Wayland reader has
// no overall deadline or size limit: whoever owns the clipboard can keep
// feeding text and stall the whole shell or fill its memory. So Qt's own paste
// paths are switched off here, and paste goes through wl-paste in a separate
// process instead, killed after two seconds and cut at 64 KB before a single
// byte reaches the shell.
//
// Qt has three paste paths and each is covered: the keyboard (Ctrl+V,
// Shift+Insert), the middle button (the primary selection), and the default
// right-click menu that Qt Quick Controls added in 6.9.
TextField {
  id: field

  readonly property int maxPasteBytes: 65536
  readonly property int pasteSeconds: 2

  // Keys handlers run before the field's own, so accepting the event here is
  // what stops Qt from reading the clipboard itself.
  Keys.onPressed: function(event) {
    if (event.matches(StandardKey.Paste)) {
      event.accepted = true
      field.guardedPaste(false)
    }
  }

  // Qt's default menu pastes through QClipboard. The field keeps cut, copy and
  // select all on the keyboard.
  ContextMenu.menu: null

  // Over the field, ahead of it, but only for the middle button: clicks,
  // selection and dragging still reach the field untouched.
  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.MiddleButton
    cursorShape: Qt.IBeamCursor
    onClicked: function(mouse) {
      if (!field.enabled || field.readOnly) return
      field.forceActiveFocus()
      field.cursorPosition = field.positionAt(mouse.x, mouse.y)
      field.guardedPaste(true)
    }
  }

  property string pasteBuffer: ""

  function guardedPaste(primary) {
    if (!field.enabled || field.readOnly || pasteProcess.running) return
    field.pasteBuffer = ""
    // No user text in the command: the only argument is the fixed flag below.
    // timeout ends a clipboard owner that never finishes; head ends one that
    // never stops, and wl-paste then dies on the closed pipe.
    pasteProcess.command = [
      "sh", "-c",
      "timeout -s KILL " + field.pasteSeconds + " wl-paste --no-newline --type text \"$@\" | head -c " + field.maxPasteBytes,
      "sh"
    ].concat(primary ? ["--primary"] : [])
    pasteProcess.running = true
    pasteLimit.restart()
  }

  // A second deadline for the pipeline itself, in case sh or head hangs.
  property Timer pasteLimit: Timer {
    interval: (field.pasteSeconds + 1) * 1000
    onTriggered: if (pasteProcess.running) pasteProcess.signal(9)
  }

  property Process pasteProcess: Process {
    stdout: SplitParser {
      onRead: function(line) {
        if (field.pasteBuffer.length > field.maxPasteBytes) return
        // A single-line field: lines run together with a space between.
        field.pasteBuffer += (field.pasteBuffer ? " " : "") + String(line || "")
      }
    }
    onExited: function(exitCode) {
      pasteLimit.stop()
      var text = field.pasteBuffer
      field.pasteBuffer = ""
      if (!text) return
      if (field.selectedText) field.remove(field.selectionStart, field.selectionEnd)
      // insert() emits textEdited itself, as a typed edit would.
      field.insert(field.cursorPosition, text)
    }
  }
}
