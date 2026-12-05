///|
const DefaultEngine = "earthshine"

///|
#cfg(platform="windows")
const PackagedEnginePath = "earthshine/bin/earthshine.exe"

///|
#cfg(not(platform="windows"))
const PackagedEnginePath = "earthshine/bin/earthshine"

///|
async test "development engine falls back to PATH when the Moon output is absent" {
  let root : @pathx.Path = @fs.tmpdir(prefix="earthshine-missing-engine-")
  defer @fs.remove(root.to_string(), recursive=true)
  let resources = root.join("desktop")
  @fs.mkdir(resources.to_string(), recursive=true)
  assert_eq(engine_command({ dir: resources, packaged: false, }), DefaultEngine)
}
