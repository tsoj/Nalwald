# begin Nimble config (version 2)
when withDir(thisDir(), system.fileExists("nimble.paths")):
  include "nimble.paths"
# end Nimble config

import std/strutils
import src/Nalwald/version

proc nativeFlags(): string =
  ## What -march=native means on this machine, as explicit flags. On hybrid CPUs this can
  ## depend on the core, and modules compiled with different CPU features can't be inlined
  ## into each other. So we ask clang only once, instead of once per module.
  let args = gorgeEx("clang -march=native -mtune=native -### -c -x c -").output
    .replace("\"", "").splitWhitespace
  for i in 0 ..< args.high:
    if args[i] in ["-target-cpu", "-tune-cpu", "-target-feature"]:
      result &= " -Xclang " & args[i] & " -Xclang " & args[i + 1]
  doAssert "-target-cpu" in result, "Couldn't find out the native CPU flags"

# Common flags
switch("cc", "clang")
switch("mm", "arc")
switch("define", "useMalloc")
switch("passL", "-lm")

when defined(buildDebug):
  switch("define", "debug")
  switch("debugger", "native")
  switch("passC", "-fno-omit-frame-pointer -g")
else:
  # Shared by default (nimble build), release, and modern
  switch("panics", "on")
  switch("define", "danger")

  switch("passC", "-flto")
  switch("passL", "-flto")

  when defined(windows):
    switch("passL", "-fuse-ld=lld")

  when defined(buildRelease):
    switch("passL", "-static")

  when defined(buildModern):
    doAssert not defined(buildGeneric), "buildGeneric and buildModern are exclusive"
    switch("passC", "-mbmi2")
    switch("passC", "-mpopcnt")

  when not defined(buildModern) and not defined(buildGeneric):
    switch("passC", nativeFlags())

var binaryName = projectName()
when defined(buildRelease):
  binaryName &= "-" & versionOrId()
when defined(buildDebug):
  binaryName &= "-debug"
when defined(buildModern):
  binaryName &= "-modern"

var outOverridden = false
block search:
  for i in 1 .. paramCount():
    let p = paramStr(i)
    for prefix in ["--out:", "-o:"]:
      if p.startsWith(prefix):
        binaryName = p[prefix.len ..^ 1]
        outOverridden = true
        break search

if not outOverridden:
  mkDir "bin"
  binaryName = "bin/" & binaryName

switch("out", binaryName)
