///|
fn title(locale : @i18n.Locale) -> String {
  match locale {
    SimplifiedChinese => "导入对话"
    TraditionalChinese => "匯入對話"
    Japanese => "会話をインポート"
    Spanish => "Importar conversación"
    English => "Import conversation"
  }
}

///|
fn label(
  locale : @i18n.Locale,
  en~ : String,
  es~ : String,
  zh~ : String,
  tw~ : String,
  ja~ : String,
) -> String {
  match locale {
    English => en
    Spanish => es
    SimplifiedChinese => zh
    TraditionalChinese => tw
    Japanese => ja
  }
}

///|
pub fn Model::view(
  self : Model,
  locale : @i18n.Locale,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  let children = if self.content is Some(content) {
    let busy = content.operation.busy()
    let description = label(
      locale,
      en="Continue this chat in the selected project. Workspace files are not imported.",
      es="Continúa este chat en el proyecto seleccionado. No se importan archivos del espacio de trabajo.",
      zh="导入到所选项目并继续对话（不含原工作区文件）。",
      tw="匯入至所選專案並繼續對話（不含原工作區檔案）。",
      ja="選択したプロジェクトに会話をインポートします（ワークスペースファイルは除く）。",
    )
    let destination = @html.p(
      class="session-import-destination",
      content.target.workspace,
    )
    [
      @rui.dialog_header([
        @rui.dialog_title(id="session-import-title", title(locale)),
      ]),
      @html.div([
        @rui.dialog_description(description),
        destination,
        @html.div(class="session-import-actions", [
          @rui.button(
            variant=Outline,
            disabled=busy,
            on_click=emit(PickFile),
            label(
              locale,
              en="Import JSON file",
              es="Importar archivo JSON",
              zh="导入 JSON 文件",
              tw="匯入 JSON 檔案",
              ja="JSON ファイルをインポート",
            ),
          ),
        ]),
        @html.div(
          class="session-import-status",
          attrs=@html.Attrs::build().role("status"),
          match content.operation {
            Ready => ""
            Reading =>
              label(
                locale,
                en="Choose a JSON file…",
                es="Elige un archivo JSON…",
                zh="请选择 JSON 文件…",
                tw="請選擇 JSON 檔案…",
                ja="JSON ファイルを選択…",
              )
            Importing =>
              label(
                locale,
                en="Importing…",
                es="Importando…",
                zh="正在导入…",
                tw="正在匯入…",
                ja="インポート中…",
              )
            Failed(failure) => failure.text(locale)
          },
        ),
      ]),
    ]
  } else {
    []
  }
  @rui.dialog(
    id=DialogId,
    class="dialog-size-medium",
    close_label=label(
      locale,
      en="Close",
      es="Cerrar",
      zh="关闭",
      tw="關閉",
      ja="閉じる",
    ),
    on_close=_ => emit(Close),
    on_cancel=emit(Close),
    attrs=@html.Attrs::build().aria_labelledby("session-import-title"),
    children,
  )
}
