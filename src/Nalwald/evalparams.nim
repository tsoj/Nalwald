import std/[os, osproc, math, strutils, compilesettings]

import zstd/[compress, decompress]

import nimchess

import types

#!fmt: off
type SinglePhaseEvalParameters = object
  kingPsqt*: array[white..black,  array[pawn..king, array[a1..h8, array[white..black, array[a1..h8, Value]]]]]
  pawnPsqt*: array[white..black,  array[knight..king, array[a1..h8, array[3, array[a2..h7, array[a2..h7, Value]]]]]]
#!fmt: on

type EvalParameters* {.requiresInit.} = seq[SinglePhaseEvalParameters]

func newEvalParameters*(): EvalParameters =
  newSeq[SinglePhaseEvalParameters](2)

const numFloats = sizeof(SinglePhaseEvalParameters) div sizeof(Value)

static:
  doAssert sizeof(SinglePhaseEvalParameters) == numFloats * sizeof(Value)

template floats(phase: SinglePhaseEvalParameters): untyped =
  cast[ptr array[numFloats, float32]](addr phase)[]

iterator iter(
    a: var EvalParameters, b: EvalParameters | bool = false
): (var float32, float32) =
  for i in a.low .. a.high:
    for j in 0 ..< numFloats:
      when b is bool:
        yield (a[i].floats[j], 0'f32)
      else:
        yield (a[i].floats[j], b[i].floats[j])

func `+=`*(a: var EvalParameters, b: EvalParameters) =
  for (x, y) in iter(a, b):
    x += y

func `*=`*(a: var EvalParameters, b: EvalParameters) =
  for (x, y) in iter(a, b):
    x *= y

func `*=`*(a: var EvalParameters, b: float32) =
  for (x, _) in a.iter:
    x *= b

func setAll*(a: var EvalParameters, b: float32) =
  for (x, _) in a.iter:
    x = b

proc toStringUncompressed(params: EvalParameters): string =
  var params = params
  for (x, _) in params.iter:
    let bits = cast[uint32](x)
    for i in 0 ..< 4:
      result.add cast[char]((bits shr (8 * i)) and 0xff)

proc toEvalParametersFromUncompressed(s: string): EvalParameters =
  result = newEvalParameters()
  var n = 0
  for (x, _) in result.iter:
    var bits: uint32 = 0
    for i in 0 ..< 4:
      bits = bits or (uint32(s[n + i].uint8) shl (8 * i))
    n += 4
    x = cast[float32](bits)

func asString(bytes: seq[byte]): string =
  result = newString(bytes.len)
  if bytes.len > 0:
    copyMem(addr result[0], unsafeAddr bytes[0], bytes.len)

proc toString*(params: EvalParameters): string =
  let raw = params.toStringUncompressed
  compress(raw.toOpenArrayByte(0, raw.high), level = 19).asString

proc toEvalParameters*(s: string): EvalParameters =
  if s.len == 0:
    raise newException(ValueError, "Empty eval params string")
  let uncompressed = decompress(s.toOpenArrayByte(0, s.high)).asString
  if uncompressed.len != newEvalParameters().toStringUncompressed.len:
    raise newException(ValueError, "Incompatible params format")
  uncompressed.toEvalParametersFromUncompressed()

const
  evalFile {.strdefine.} = ""
  # Allows building without a params file (using all-zero params instead)
  allowEmptyEval {.booldefine.} = false
  projectDir = currentSourcePath().parentDir & "/../../"

func inProjectDir(path: string): string =
  if path.isAbsolute:
    path
  else:
    projectDir & path

proc missingEvalFile(msg: string) {.compileTime.} =
  if allowEmptyEval:
    echo "WARNING! ", msg
  else:
    doAssert false, msg & " (use -d:allowEmptyEval to build with all-zero eval params)"

proc fileSha256*(path: string): string =
  ## Uses the hash tool of the operating system, since hashing the params file in
  ## the Nim VM is too slow. Works at compile time and at runtime.
  ## Returns an empty string if no tool is available.
  let file = path.quoteShell
  for command in [
    "sha256sum " & file, # Linux
    "shasum -a 256 " & file, # macOS
    "certutil -hashfile " & file & " SHA256", # Windows
  ]:
    var
      output: string
      exitCode: int
    when nimvm:
      (output, exitCode) = gorgeEx(command)
    else:
      (output, exitCode) = execCmdEx(command)
    if exitCode != 0:
      continue
    for line in output.splitLines:
      # Old certutil versions put spaces between the bytes
      for candidate in [line.split(' ')[0], line.replace(" ", "")]:
        if candidate.len == 64 and candidate.allCharsInSet(HexDigits):
          return candidate.toLowerAscii

proc loadEvalFile(): string {.compileTime.} =
  var
    file = evalFile
    expectedHash = ""

  if file == "":
    # Look up the current eval params file in the settings file written by
    # the optimization program
    const
      paramsDir = "res/params/"
      settingsFile = paramsDir & "settings.txt"
    if not fileExists settingsFile.inProjectDir:
      missingEvalFile "Couldn't find eval params settings file at " & settingsFile
      return ""
    for line in staticRead(settingsFile.inProjectDir).splitLines:
      if line.startsWith "file:":
        file = paramsDir & line.split(':', maxsplit = 1)[1].strip
      elif line.startsWith "sha256:":
        expectedHash = line.split(':', maxsplit = 1)[1].strip.toLowerAscii
    if file == "":
      missingEvalFile "No 'file:' entry found in " & settingsFile
      return ""

  let path = file.inProjectDir
  if not fileExists path:
    missingEvalFile "Couldn't find eval params at " & file
    return ""

  # Settings files of older params don't contain a hash
  if expectedHash != "":
    let hash = path.fileSha256
    if hash == "":
      echo "WARNING! Couldn't compute the SHA-256 of ", file
    else:
      doAssert hash == expectedHash,
        "SHA-256 of " & file & " is " & hash & ", but settings.txt says " & expectedHash

  staticRead(path)

# Things like `nim check`, nimsuggest, or `nim doc` don't need the proper eval params
const isBuild =
  querySetting(SingleValueSetting.command).normalize in
  ["c", "cc", "compile", "compiletoc", "cpp", "compiletocpp", "r"]

const defaultEvalParametersString =
  when isBuild:
    loadEvalFile()
  else:
    ""

doAssert allowEmptyEval or defaultEvalParametersString != "",
  "Nalwald was built without eval params"

let defaultEvalParametersData* = block:
  var ep = newEvalParameters()
  try:
    ep = defaultEvalParametersString.toEvalParameters()
  except ValueError:
    echo "WARNING! Default eval params not used: ", getCurrentExceptionMsg()
  ep

template defaultEvalParameters*(): EvalParameters =
  {.cast(noSideEffect).}:
    defaultEvalParametersData
