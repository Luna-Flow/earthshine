// Feature-owned UI messages; both locales are exhaustive.

///|
priv enum UiMessage {
  NewTab
  JobsLabel
  GithubHint
  JobsHint
  WorkflowsLabel
  WorkflowsHint
  ReviewChanges
  ReviewHint
  SearchLabel
  SearchHint
  OpenFile
  OpenFileHint
  OverviewLabel
  OverviewHint
}

///|
fn ui(locale : @i18n.Locale, message : UiMessage) -> String {
  match (locale, message) {
    (English, OverviewLabel) => "Overview"
    (Spanish, OverviewLabel) => "Resumen"
    (SimplifiedChinese, OverviewLabel) => "概览"
    (TraditionalChinese, OverviewLabel) => "概覽"
    (Japanese, OverviewLabel) => "概要"
    (English, OverviewHint) =>
      "What this conversation works on, runs, and its scheduled turns"
    (Spanish, OverviewHint) =>
      "En qué trabaja esta conversación, qué ejecuta y sus turnos programados"
    (SimplifiedChinese, OverviewHint) =>
      "此对话处理的内容、后台任务和定时回合"
    (TraditionalChinese, OverviewHint) =>
      "此對話處理的內容、背景任務和定時回合"
    (Japanese, OverviewHint) =>
      "この会話の作業内容、実行中のタスク、定期ターン"
    (English, NewTab) => "New Tab"
    (Spanish, NewTab) => "Nueva pestaña"
    (SimplifiedChinese, NewTab) => "新建标签页"
    (TraditionalChinese, NewTab) => "新建標籤頁"
    (Japanese, NewTab) => "新しいタブ"
    (English, GithubHint) => "GitHub pull requests and issues"
    (Spanish, GithubHint) => "Solicitudes de cambios e incidencias de GitHub"
    (SimplifiedChinese, GithubHint) => "GitHub 拉取请求和议题"
    (TraditionalChinese, GithubHint) => "GitHub 提取要求和議題"
    (Japanese, GithubHint) => "GitHub のプルリクエストと Issue"
    (English, JobsLabel) => "Jobs"
    (Spanish, JobsLabel) => "Trabajos"
    (SimplifiedChinese, JobsLabel) => "后台任务"
    (TraditionalChinese, JobsLabel) => "背景任務"
    (Japanese, JobsLabel) => "バックグラウンドジョブ"
    (English, JobsHint) => "Background jobs and retained output"
    (Spanish, JobsHint) => "Trabajos en segundo plano y salida guardada"
    (SimplifiedChinese, JobsHint) => "后台任务及保留的输出"
    (TraditionalChinese, JobsHint) => "背景任務及保留的輸出"
    (Japanese, JobsHint) =>
      "バックグラウンドジョブと保存された出力"
    (English, WorkflowsLabel) => "Workflows"
    (Spanish, WorkflowsLabel) => "Flujos de trabajo"
    (SimplifiedChinese, WorkflowsLabel) => "工作流"
    (TraditionalChinese, WorkflowsLabel) => "工作流"
    (Japanese, WorkflowsLabel) => "ワークフロー"
    (English, WorkflowsHint) => "Subagents this conversation delegated to"
    (Spanish, WorkflowsHint) =>
      "Subagentes en los que ha delegado esta conversación"
    (SimplifiedChinese, WorkflowsHint) => "此对话委派的子智能体"
    (TraditionalChinese, WorkflowsHint) => "此對話委派的子代理程式"
    (Japanese, WorkflowsHint) => "このチャットのサブエージェント"
    (English, ReviewChanges) => "Review Changes"
    (Spanish, ReviewChanges) => "Revisar cambios"
    (SimplifiedChinese, ReviewChanges) => "审阅更改"
    (TraditionalChinese, ReviewChanges) => "審閱更改"
    (Japanese, ReviewChanges) => "変更をレビュー"
    (English, ReviewHint) => "Review changed files and diffs"
    (Spanish, ReviewHint) => "Revisar archivos modificados y diferencias"
    (SimplifiedChinese, ReviewHint) => "审阅文件更改和差异"
    (TraditionalChinese, ReviewHint) => "審閱檔案更改和差異"
    (Japanese, ReviewHint) => "ファイルの変更と差分をレビュー"
    (English, SearchLabel) => "Search"
    (Spanish, SearchLabel) => "Buscar"
    (SimplifiedChinese, SearchLabel) => "搜索"
    (TraditionalChinese, SearchLabel) => "搜尋"
    (Japanese, SearchLabel) => "検索"
    (English, SearchHint) => "Search across files"
    (Spanish, SearchHint) => "Buscar en archivos"
    (SimplifiedChinese, SearchHint) => "跨文件搜索"
    (TraditionalChinese, SearchHint) => "跨檔案搜尋"
    (Japanese, SearchHint) => "ファイルを横断検索"
    (English, OpenFile) => "Open File"
    (Spanish, OpenFile) => "Abrir archivo"
    (SimplifiedChinese, OpenFile) => "打开文件"
    (TraditionalChinese, OpenFile) => "開啟檔案"
    (Japanese, OpenFile) => "ファイルを開く"
    (English, OpenFileHint) => "Open a workspace file"
    (Spanish, OpenFileHint) => "Abrir un archivo del espacio de trabajo"
    (SimplifiedChinese, OpenFileHint) => "打开工作区文件"
    (TraditionalChinese, OpenFileHint) => "開啟工作區檔案"
    (Japanese, OpenFileHint) => "ワークスペースのファイルを開く"
  }
}
