///|
test "avatar_initial shows the login's first character, uppercased" {
  assert_eq(@sidebar.avatar_initial("alice"), "A")
  assert_eq(@sidebar.avatar_initial(" bob"), "B")
  assert_eq(@sidebar.avatar_initial("李雷"), "李")
  assert_eq(@sidebar.avatar_initial(""), "")
}
