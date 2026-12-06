# Desktop conversation export

For a saved local or remote Work conversation, **Export conversation** opens a
modal with **Download**. The modal captures the selected conversation,
workspace and archive placement; changing the active conversation cannot redirect
an outstanding export. Download uses the existing standalone HTML visualizer.
Work includes its recorded tool inputs/outputs and direct subruns.

Desktop Download uses the native save dialog, then opens the saved file.
Browsers download the standalone HTML directly. Cancelling the
save dialog keeps the export modal open. A file that was saved but could not be
opened is reported as saved, with its path.

## Import

**Import conversation** creates a new conversation from an export's JSON file,
into a local workspace from the project row's menu. The imported conversation
keeps its exported records, including its system prompt; workspace files are
not part of an export.

## Native commands

`session.export` is the window-only local save operation and requires
`{session, workspace, title, archived}`. `session.snapshot` captures those same
source fields for remote/browser downloads. `session.snapshot_save` saves a
client-rendered download of a remote conversation through the window.

## Verification

The automated checks are the `frontend/export_dialog` JS tests and
`desktop/e2e/tests/export_conversation.spec.js` after building the browser
package. Import is covered by `frontend/session_import` tests and
`frontend/conversation_transfer_wbtest.mbt`. Browser tests substitute the
native transport, not the product UI.
