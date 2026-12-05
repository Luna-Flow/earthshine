///|
#derive(Eq)
pub(all) enum BridgeProblem {
  Unavailable
  MalformedReply(String)
  SshUnavailable
  SshReplyRetired
  ConnectionDown
  ConnectionClosed
  ConnectionLost
  RequestFailed
  External(String)
}

///|
pub fn BridgeProblem::text(
  self : BridgeProblem,
  locale : @i18n.Locale,
) -> String {
  match (locale, self) {
    (English, Unavailable) => "Earthshine bridge unavailable"
    (Spanish, Unavailable) => "El puente de Earthshine no está disponible"
    (SimplifiedChinese, Unavailable) => "Earthshine 桥接服务不可用"
    (TraditionalChinese, Unavailable) => "Earthshine 橋接服務無法使用"
    (Japanese, Unavailable) => "Earthshine ブリッジを利用できません"
    (English, MalformedReply(op)) => "Malformed reply from \{op}"
    (Spanish, MalformedReply(op)) => "Respuesta no válida de \{op}"
    (SimplifiedChinese, MalformedReply(op)) => "\{op} 返回了无效响应"
    (TraditionalChinese, MalformedReply(op)) => "\{op} 回傳了無效回應"
    (Japanese, MalformedReply(op)) => "\{op} からの応答が不正です"
    (English, SshUnavailable) => "SSH connection is unavailable"
    (Spanish, SshUnavailable) => "La conexión SSH no está disponible"
    (SimplifiedChinese, SshUnavailable) => "SSH 连接不可用"
    (TraditionalChinese, SshUnavailable) => "SSH 連線無法使用"
    (Japanese, SshUnavailable) => "SSH 接続を利用できません"
    (English, SshReplyRetired) =>
      "SSH reply belongs to a retired connection; refresh to reconcile"
    (Spanish, SshReplyRetired) =>
      "La respuesta SSH pertenece a una conexión retirada; actualiza para reconciliar el estado"
    (SimplifiedChinese, SshReplyRetired) =>
      "SSH 响应属于已失效的连接；请刷新以同步状态"
    (TraditionalChinese, SshReplyRetired) =>
      "SSH 回應屬於已失效的連線；請重新整理以同步狀態"
    (Japanese, SshReplyRetired) =>
      "SSH 応答は無効になった接続のものです。更新して状態を同期してください"
    (English, ConnectionDown) => "Earthshine connection is down"
    (Spanish, ConnectionDown) =>
      "La conexión de Earthshine no está disponible"
    (SimplifiedChinese, ConnectionDown) => "Earthshine 连接已中断"
    (TraditionalChinese, ConnectionDown) => "Earthshine 連線已中斷"
    (Japanese, ConnectionDown) => "Earthshine 接続が切断されています"
    (English, ConnectionClosed) => "Earthshine connection closed"
    (Spanish, ConnectionClosed) => "Se cerró la conexión de Earthshine"
    (SimplifiedChinese, ConnectionClosed) => "Earthshine 连接已关闭"
    (TraditionalChinese, ConnectionClosed) => "Earthshine 連線已關閉"
    (Japanese, ConnectionClosed) => "Earthshine 接続が閉じられました"
    (English, ConnectionLost) => "Earthshine connection lost"
    (Spanish, ConnectionLost) => "Se perdió la conexión de Earthshine"
    (SimplifiedChinese, ConnectionLost) => "Earthshine 连接已断开"
    (TraditionalChinese, ConnectionLost) => "Earthshine 失去連線"
    (Japanese, ConnectionLost) => "Earthshine 接続が失われました"
    (English, RequestFailed) => "request failed"
    (Spanish, RequestFailed) => "la solicitud falló"
    (SimplifiedChinese, RequestFailed) => "请求失败"
    (TraditionalChinese, RequestFailed) => "請求失敗"
    (Japanese, RequestFailed) => "リクエストに失敗しました"
    (_, External(detail)) => detail
  }
}
