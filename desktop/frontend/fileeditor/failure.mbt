///|
/// File-operation causes stay semantic until the current locale is rendered.
#derive(Eq)
pub(all) enum Failure {
  HostFileOwnerChanged
  HostDirectoryOwnerChanged
  Bridge(@interop.BridgeProblem)
  FileWatchingFailed(@interop.BridgeProblem)
  DefinitionFailed(@interop.BridgeProblem)
  ReferencesFailed(@interop.BridgeProblem)
  CaptureUnavailable
  CaptureSubmissionDeclined
  Diagnostic(String)
  OfficeCitationUnavailable
  ExcelCopyTooLarge
  OfficeSelectionFailed
  OfficePreviewFailed
  PdfPreviewFailed
}

///|
pub fn Failure::text(self : Failure, locale : @i18n.Locale) -> String {
  match self {
    HostFileOwnerChanged =>
      match locale {
        English => "File root moved before read."
        SimplifiedChinese => "读取前根目录已切换主机。"
        TraditionalChinese => "讀取前根目錄已移至另一主機。"
        Japanese =>
          "読み取り前にルートが別ホストへ移動しました。"
        Spanish => "La raíz cambió de host antes de leer."
      }
    HostDirectoryOwnerChanged =>
      match locale {
        English => "File root moved before directory read."
        SimplifiedChinese => "读取目录前根目录已切换主机。"
        TraditionalChinese => "讀取目錄前根目錄已移至另一主機。"
        Japanese =>
          "ディレクトリ読み取り前にルートが別ホストへ移動しました。"
        Spanish => "La raíz cambió de host antes de leer el directorio."
      }
    Bridge(problem) => problem.text(locale)
    FileWatchingFailed(problem) => {
      let detail = problem.text(locale)
      match locale {
        English => "File watching failed: \{detail}"
        SimplifiedChinese => "文件监听失败：\{detail}"
        TraditionalChinese => "檔案監看失敗：\{detail}"
        Japanese => "ファイルの監視に失敗しました：\{detail}"
        Spanish => "Falló la supervisión de archivos: \{detail}"
      }
    }
    DefinitionFailed(problem) => {
      let detail = problem.text(locale)
      match locale {
        English => "Go to definition failed: \{detail}"
        SimplifiedChinese => "转到定义失败：\{detail}"
        TraditionalChinese => "移至定義失敗：\{detail}"
        Japanese => "定義への移動に失敗しました：\{detail}"
        Spanish => "No se pudo ir a la definición: \{detail}"
      }
    }
    ReferencesFailed(problem) => {
      let detail = problem.text(locale)
      match locale {
        English => "Find references failed: \{detail}"
        SimplifiedChinese => "查找引用失败：\{detail}"
        TraditionalChinese => "尋找參考失敗：\{detail}"
        Japanese => "参照の検索に失敗しました：\{detail}"
        Spanish => "No se pudieron buscar referencias: \{detail}"
      }
    }
    CaptureUnavailable => capture_unavailable_message(locale)
    CaptureSubmissionDeclined => capture_submission_declined_message(locale)
    Diagnostic(detail) => detail
    OfficeCitationUnavailable => ui(locale, OfficeCitationUnavailable)
    ExcelCopyTooLarge => ui(locale, ExcelCopyTooLarge)
    OfficeSelectionFailed => ui(locale, OfficeSelectionFailed)
    OfficePreviewFailed => ui(locale, OfficePreviewFailed)
    PdfPreviewFailed => ui(locale, PdfPreviewFailed)
  }
}
