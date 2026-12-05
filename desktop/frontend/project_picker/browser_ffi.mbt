// Browser bindings not yet exposed by Rabbita. Keep foreign definitions
// together, separate from application state and interaction policy.

///|
extern "js" fn clipboard_text(event : @dom.Event) -> @js.Nullable[String] =
  #| event => event.clipboardData?.getData("text/plain") ?? null

///|
extern "js" fn focus_path_input(select_all : Bool) -> Unit =
  #| (selectAll) => {
  #|   // Retry on later frames when the patch has not produced the input yet,
  #|   // as `focus_after_render` in the main package does (3 extra frames).
  #|   // A retry gives up once the user moved focus elsewhere (see
  #|   // `focus_with_retry` in the main package).
  #|   const origin = document.activeElement;
  #|   const attempt = (left) => {
  #|     const active = document.activeElement;
  #|     if (left < 3 && active !== origin && active !== document.body) return;
  #|     const input = document.getElementById("project-picker-path-input");
  #|     if (!input) {
  #|       if (left > 0) requestAnimationFrame(() => attempt(left - 1));
  #|       return;
  #|     }
  #|     input.focus();
  #|     if (selectAll) return input.select();
  #|     const end = input.value.length;
  #|     input.setSelectionRange(end, end);
  #|   };
  #|   attempt(3);
  #| }
