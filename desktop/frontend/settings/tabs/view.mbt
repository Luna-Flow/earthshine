///|
pub fn Section::id(self : Section) -> String {
  match self {
    General => "general"
    Account => "account"
    Devices => "devices"
    Engine => "engine"
    Connectors => "connectors"
    Connections => "connections"
    ArchivedChats => "archived-chats"
    SystemSettings => "system"
  }
}

///|
pub fn Section::label(self : Section, locale : @i18n.Locale) -> String {
  match self {
    General => @settings.text(locale, General)
    Account => @settings.text(locale, Account)
    Devices => @settings.text(locale, Devices)
    Engine => @settings.text(locale, Engine)
    Connectors => "MCP"
    Connections => @settings.text(locale, Connections)
    ArchivedChats => @archived_chats.text(locale, Title)
    SystemSettings => @settings.text(locale, SystemSettings)
  }
}

///|
pub fn Section::available(
  self : Section,
  desktop~ : Bool,
  host~ : Bool,
  account~ : Bool,
) -> Bool {
  match self {
    General | Account | ArchivedChats => true
    Devices => !desktop && account
    Engine => host
    Connectors => desktop || account
    Connections | SystemSettings => desktop
  }
}

///|
fn settings_page(
  select : @cmd.Emit[Section],
  locale : @i18n.Locale,
  selected : Section,
  narrow : Bool,
  available : Array[Section],
  contents : Map[Section, @html.Html],
) -> @html.Html {
  let orientation = if narrow { @rui.TabsHorizontal } else { @rui.TabsVertical }
  let triggers : Array[@html.Html] = []
  let panels : Array[@html.Html] = []
  for section in available {
    let value = section.id()
    let trigger_id = "settings-tab-" + value
    let panel_id = "settings-panel-" + value
    let label = section.label(locale)
    triggers.push(
      @rui.tabs_trigger(
        value~,
        selected=section == selected,
        id=trigger_id,
        controls=panel_id,
        on_value_change=@cmd.Emit(_ => select(section)),
        class="settings-tab",
        label,
      ),
    )
    panels.push(
      @rui.tabs_content(
        value~,
        selected=section == selected,
        force_mount=contents.contains(section),
        id=panel_id,
        labelledby=trigger_id,
        class="settings-tab-panel dialog-content",
        [
          @html.div(
            class="form-layout",
            [
              ..if section == Engine ||
                section == Connections ||
                section == ArchivedChats ||
                section == SystemSettings {
                [@html.h2(label)]
              } else {
                []
              },
              contents.get(section).unwrap_or(@html.nothing),
            ],
          ),
        ],
      ),
    )
  }
  @rui.tabs_root(
    value=selected.id(),
    orientation~,
    class="settings-page settings-tabs",
    [
      @rui.tabs_list(
        orientation~,
        aria_label=@settings.text(locale, Preferences),
        class="settings-tab-list",
        triggers,
      ),
      @html.div(class="settings-tab-panels", panels),
    ],
  )
}
