// Feature-owned UI messages; both locales are exhaustive.

///|
priv enum UiMessage {
  ExportConversation
  CloseDialog
  DownloadDescription
  SavingLabel
  DownloadLabel
  ChooseSavePath
}

///|
fn ui(locale : @i18n.Locale, message : UiMessage) -> String {
  match (locale, message) {
    (English, ExportConversation) => "Export conversation"
    (Spanish, ExportConversation) => "Exportar conversación"
    (SimplifiedChinese, ExportConversation) => "导出对话"
    (TraditionalChinese, ExportConversation) => "匯出對話"
    (Japanese, ExportConversation) => "チャットをエクスポート"
    (English, CloseDialog) => "Close export dialog"
    (Spanish, CloseDialog) => "Cerrar diálogo de exportación"
    (SimplifiedChinese, CloseDialog) => "关闭导出对话框"
    (TraditionalChinese, CloseDialog) => "關閉匯出對話方塊"
    (Japanese, CloseDialog) => "エクスポートダイアログを閉じる"
    (English, DownloadDescription) =>
      "Download saves this conversation as HTML on this computer."
    (Spanish, DownloadDescription) =>
      "Descargar guarda esta conversación como HTML en este equipo."
    (SimplifiedChinese, DownloadDescription) =>
      "下载会将此对话以 HTML 保存到这台电脑。"
    (TraditionalChinese, DownloadDescription) =>
      "下載會將此對話以 HTML 儲存到這台電腦。"
    (Japanese, DownloadDescription) =>
      "ダウンロードすると、この会話を HTML としてこのコンピューターに保存します。"
    (English, SavingLabel) => "Saving…"
    (Spanish, SavingLabel) => "Guardando…"
    (SimplifiedChinese, SavingLabel) => "正在保存…"
    (TraditionalChinese, SavingLabel) => "正在儲存…"
    (Japanese, SavingLabel) => "保存中…"
    (English, DownloadLabel) => "Download"
    (Spanish, DownloadLabel) => "Descargar"
    (SimplifiedChinese, DownloadLabel) => "下载"
    (TraditionalChinese, DownloadLabel) => "下載"
    (Japanese, DownloadLabel) => "ダウンロード"
    (English, ChooseSavePath) => "Choose where to save the HTML file."
    (Spanish, ChooseSavePath) => "Elige dónde guardar el archivo HTML."
    (SimplifiedChinese, ChooseSavePath) =>
      "选择 HTML 文件的保存位置。"
    (TraditionalChinese, ChooseSavePath) =>
      "選擇 HTML 檔案的儲存位置。"
    (Japanese, ChooseSavePath) =>
      "HTML ファイルの保存先を選択してください。"
  }
}
