///|
/// The window saves its own host's conversation directly. Any other source
/// is captured on its host and saved by the window, or offered as a browser
/// download.
fn Model::download(
  self : Model,
  emit : @cmd.Emit[Msg],
  content : Content,
  desktop~ : Bool,
) -> @cmd.Cmd {
  let generation = self.generation
  let { channel, source, .. } = content
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result : Result[@protocol.SessionExportReply, Failure] = try {
        let reply = if desktop && channel is Local {
          @interop.bridge_request(Local, @commands.session_export, source)
        } else {
          let files = @interop.bridge_request(
            channel, @commands.session_snapshot, source,
          )
          if desktop {
            @interop.bridge_request(Local, @commands.session_snapshot_save, {
              session: source.session,
              html: files.html,
            })
          } else {
            let blob = @dom.Blob::from_bytes(
              @utf8.encode(files.html),
              "text/html;charset=utf-8",
            )
            let urls : @js.Value = @js.globalThis.get_with_string("URL")
            let url : String = urls.apply_with_string("createObjectURL", [
              @js.Value::cast_from(blob),
            ])
            let anchor = @dom.document().create_element("a")
            anchor.set_attribute("href", url)
            anchor.set_attribute("download", "conversation.html")
            if anchor.to_html_element() is Some(element) {
              element.click()
            }
            @base_browser.schedule_timeout(
              () => {
                let _ : Unit = urls.apply_with_string("revokeObjectURL", [
                  @js.Value::cast_from(url),
                ])
              },
              1000,
            )
            |> ignore
            @protocol.SessionExportReply::{
              path: Some("conversation.html"),
              opened: false,
            }
          }
        }
        Ok(reply)
      } catch {
        error => Err(Bridge(@interop.bridge_problem(error)))
      }
      scheduler.add(emit(Downloaded(generation~, result)))
    })
    |> ignore
  })
}
