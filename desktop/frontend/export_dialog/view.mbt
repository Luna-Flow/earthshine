///|
/// Always mount the native HTML dialog at a stable position. showModal gives
/// it keyboard focus containment, Escape dismissal, and focus restoration
/// without adding DOM bindings or letting background controls receive clicks.
pub fn Model::view(
  locale~ : @i18n.Locale = English,
  self : Model,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  let children = if self.content is Some(content) {
    let header = @rui.dialog_header([
      @rui.dialog_title(
        id=self.id_prefix + "-title",
        ui(locale, ExportConversation),
      ),
    ])
    let actions = @rui.dialog_footer([
      @rui.button(
        variant=Outline,
        disabled=content.operation is Downloading,
        on_click=emit(Download),
        if content.operation is Downloading {
          ui(locale, SavingLabel)
        } else {
          ui(locale, DownloadLabel)
        },
      ),
    ])
    let status = match content.operation {
      Ready => @html.nothing
      Downloading => @html.span(ui(locale, ChooseSavePath))
      Failed(failure) => @html.div(class="export-error", failure.text(locale))
      Saved(path~, opened~) =>
        @html.div(
          if opened {
            dynamic_text(locale, DSaved(path.to_string()))
          } else {
            dynamic_text(locale, DSavedNotOpened(path.to_string()))
          },
        )
    }
    [
      header,
      @html.div([
        @rui.dialog_description(
          id=self.id_prefix + "-description",
          ui(locale, DownloadDescription),
        ),
        @html.div(
          class="export-status",
          attrs=@html.Attrs::build().aria_live("polite"),
          status,
        ),
      ]),
      actions,
    ]
  } else {
    []
  }
  @rui.dialog(
    id=self.id_prefix + "-dialog",
    class="dialog-size-medium",
    close_label=ui(locale, CloseDialog),
    on_close=_ => emit(Close),
    on_cancel=emit(Close),
    attrs=@html.Attrs::build()
      .aria_labelledby(self.id_prefix + "-title")
      .aria_describedby(self.id_prefix + "-description"),
    children,
  )
}
