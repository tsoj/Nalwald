import ../evalparams, ../eval, ../version, datautils, piecevaluecalc

import std/[times, strformat, strutils, math, os]

proc optimize(
    start: EvalParameters,
    data: TrainingData,
    maxNumEpochs = 30,
    startLr = 0.1,
    finalLr = 0.0002,
): (EvalParameters, float) =
  var solution = start
  let errorSample = data.sample(1_000_000)

  echo "starting error: ",
    fmt"{solution.error(errorSample):>9.7f}", ", starting lr: ", startLr

  let lrDecay = pow(finalLr / startLr, 1.0 / float(maxNumEpochs * data.len))
  doAssert startLr > finalLr,
    "Starting learning rate must be strictly bigger than the final learning rate"
  doAssert finalLr == startLr or lrDecay < 1.0,
    "lrDecay should be smaller than one if the learning rate should decrease"

  var lr = startLr

  for epoch in 1 .. maxNumEpochs:
    let startTime = now()

    for entries in data.shuffledShards:
      for entry in entries:
        solution.addGradient(lr, entry.position, entry.outcome)
        lr *= lrDecay

    let
      error = solution.error(errorSample)
      passedTime = now() - startTime
    echo fmt"Epoch {epoch}, error: {error:>9.7f}, lr: {lr:.3f}, time: {passedTime.inSeconds} s"

  let finalError = solution.error(data)
  echo fmt"Final error: {finalError:>9.7f}"

  (solution, finalError)

when isMainModule:
  static:
    doAssert not gitHasUnstagedChanges or defined(allowDirtyGit),
      "optimization must be compiled without unstaged git changes"

  let startTime = now()

  # Check this now instead of only finding out after the training
  if fileSha256(getAppFilename()) == "":
    quit "No SHA-256 tool found (tried sha256sum, shasum, and certutil)"

  # Datasets are given as "dir" or "dir=scoreTargetWeight" command line
  # params. Without params, all datasets in res/data/ are used.
  var dataDirs = commandLineParams()
  if dataDirs.len == 0:
    for dir in walkDirs("res/data/datagen_*"):
      dataDirs.add dir

  var data = initTrainingData(tmpDirPrefix = "res/data/tmp_training_")
  for param in dataDirs:
    let parts = param.split('=')
    case parts.len
    of 1:
      data.addDataDir parts[0]
    of 2:
      data.addDataDir(parts[0], scoreTargetWeight = parts[1].parseFloat)
    else:
      quit "Invalid dataset param: " & param

  doAssert data.len > 0, "No training data found"

  echo "Total number of entries: ", data.len

  let (ep, finalError) = newEvalParameters().optimize(data)

  const epDir = "res/params/"
  let
    epFileBaseName =
      &"""default_{startTime.format("yyyy-MM-dd-HH-mm-ss")}_{versionOrId()}"""
    unhashedFilePath = epDir & epFileBaseName & ".zst"

  # Save first and add the hash to the name afterwards, so that the trained params
  # can't get lost if the hashing fails
  createDir epDir
  writeFile unhashedFilePath, ep.toString

  let epHash = fileSha256(unhashedFilePath)
  doAssert epHash != "", "Couldn't compute the SHA-256 of " & unhashedFilePath

  let epFileName = &"{epFileBaseName}_{epHash[0 ..< 12]}.zst"
  moveFile unhashedFilePath, epDir & epFileName
  echo "Wrote to: ", epDir & epFileName

  const settingsFileName = epDir & "settings.txt"
  let settingsContent = &"""
file: {epFileName}
sha256: {epHash}
date: {startTime}
commit: {commitHash()}
final error: {finalError}
datasets:
{dataDirs.join("\n").indent(2)}
"""
  writeFile settingsFileName, settingsContent
  echo "Wrote to: ", settingsFileName

  const pieceValueFileName = "src/Nalwald/piecevalues.nim"
  let
    pieceValueString = ep.pieceValuesAsString(data.sample(10_000_000))
    pieceValueFileContent = &"""
import nimchess

import types

#!fmt: off
func value*(piece: Piece): Value =
  const table = [{pieceValueString}king: valueCheckmate, noPiece: 0.Value]
  table[piece]
#!fmt: on
"""

  writeFile pieceValueFileName, pieceValueFileContent
  echo "Wrote to: ", pieceValueFileName

  echo "Total time: ", now() - startTime
