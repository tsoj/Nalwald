import
  std/[
    os, exitprocs, math, parseutils, random, streams, strutils, strformat, tables, times
  ]

import nimchess
import zstd/decompress

import ../evalparams, ../eval, ../piecevalues

type
  Entry* = object
    position*: Position # always white to move (mirrored during loading if necessary)
    outcome*: float # target winning probability from the side to move's perspective

  RawEntry = object
    position: Position
    score: float32 # search score in pawns from the side to move's perspective
    outcome: float32 # game result from the side to move's perspective
    dataset: int32 # index into `TrainingData.datasets`

  Dataset = object
    k: float
    scoreTargetWeight: float

  ScoreCounts = CountTable[tuple[score, outcome: float32]]

  TrainingData* = object
    ## Training entries that are stored on disk, randomly distributed among
    ## `numShards` shards, so that only one shard at a time has to be in memory.
    dir: string
    numEntries: int
    datasets: seq[Dataset]

const
  numShards = 256
  pgnChunkSize = 1_000_000 # bytes

func stmRelative(x: float, us: Color): float =
  if us == white:
    x
  else:
    1.0 - x

func parseScore(annotation: string): float32 =
  ## Converts the UCI-style search score ("cp 59" or "mate 3") that datagen writes
  ## for each move to pawns. It is from the perspective of the side to move.
  var value: int
  if annotation.startsWith("cp ") and annotation.parseInt(value, start = 3) > 0:
    # roughly undo the centipawn scaling
    pawn.value * value.float / 100.0
  elif annotation.startsWith("mate ") and annotation.parseInt(value, start = 5) > 0:
    doAssert value != 0
    if value > 0:
      Inf
    else:
      -Inf
  else:
    raise newException(ValueError, "Unknown annotation format: " & annotation)

iterator rawEntries(game: Game, dataset: int): RawEntry =
  let whiteResult =
    case game.result
    of "1-0": 1.0
    of "0-1": 0.0
    of "1/2-1/2": 0.5
    else: NaN

  if not whiteResult.isNaN:
    let positions = game.positions
    for i in 0 ..< game.annotatedMoves.len:
      let
        position = positions[i]
        (move, annotation) = game.annotatedMoves[i]

      # # Skip noisy positions where the played move is a capture or promotion.
      # if move.isTactical: # TODO: test if this helps
      #   continue

      yield RawEntry(
        position: if position.us == black: position.mirrorVertically else: position,
        score: annotation.parseScore,
        outcome: whiteResult.stmRelative(position.us).float32,
        dataset: dataset.int32,
      )

iterator games(pgnZstFileName: string): Game =
  ## Reads the PGN in chunks, to not have all games in memory at the same time.
  # Datagen writes with a streaming compressor, so the frame content size is
  # unknown and we have to use streaming decompression too.
  let fileStream = newFileStream(pgnZstFileName, fmRead)
  doAssert fileStream != nil, "Failed to open " & pgnZstFileName
  var
    zstStream = newDecompressStream(fileStream)
    content = ""
  while not zstStream.atEnd:
    content.add zstStream.readStr(pgnChunkSize)
    # The last game may be incomplete, so keep it for the next chunk
    let lastGameStart = content.rfind("\n[Event ") + 1
    if lastGameStart > 0:
      for game in content[0 ..< lastGameStart].readPgnFromString(
        suppressWarnings = true
      ):
        yield game
      content = content[lastGameStart .. ^1]
  zstStream.close()
  fileStream.close()

  for game in content.readPgnFromString(suppressWarnings = true):
    yield game

func shardFileName(data: TrainingData, shard: int): string =
  data.dir / fmt"shard-{shard}.bin"

func scorePredictionError(scoreCounts: ScoreCounts, k: float): float =
  var numEntries = 0
  for (entry, count) in scoreCounts.pairs:
    result +=
      count.float * error(entry.outcome.float, entry.score.float.winningProbability(k))
    numEntries += count
  result /= numEntries.float

func optimalK(scoreCounts: ScoreCounts): float =
  # Golden section search for the k that makes the search scores predict the
  # game outcomes best.
  const invPhi = (sqrt(5.0) - 1.0) / 2.0
  var
    lo = 0.001
    hi = 10.0
  while hi - lo > 0.0001:
    let
      a = hi - (hi - lo) * invPhi
      b = lo + (hi - lo) * invPhi
    if scoreCounts.scorePredictionError(a) < scoreCounts.scorePredictionError(b):
      hi = b
    else:
      lo = a
  (lo + hi) / 2.0

proc initTrainingData*(tmpDirPrefix: string): TrainingData =
  ## Creates a directory for temporary files, which need about 11 kB per game.
  ## It gets deleted when the program exits.
  for dir in walkDirs(tmpDirPrefix & "*"):
    echo "WARNING! Found temporary files of another run, delete them if it isn't running anymore: ",
      dir

  let dir = tmpDirPrefix & now().format("yyyy-MM-dd-HH-mm-ss")
  doAssert not dirExists(dir), "Directory already exists: " & dir
  createDir dir

  addExitProc(
    proc() =
      removeDir dir
  )
  # Without this, the exit procs don't run when interrupted
  setControlCHook(
    proc() {.noconv.} =
      quit "Interrupted by Ctrl-C"
  )

  TrainingData(dir: dir)

func len*(data: TrainingData): int =
  data.numEntries

proc addDataDir*(data: var TrainingData, dir: string, scoreTargetWeight = 0.5) =
  ## Adds all datagen PGNs of the dataset `dir`. The training target is a
  ## linear combination of the game outcome and the search score converted to
  ## a winning probability, with the sigmoid scale k fitted on this dataset.
  doAssert scoreTargetWeight in 0.0 .. 1.0

  var
    rng = initRand(data.datasets.len + 1)
    shardFiles: array[numShards, File]
    scoreCounts: ScoreCounts
    numEntries = 0

  for shard, file in shardFiles.mpairs:
    file = open(data.shardFileName(shard), fmAppend, bufSize = 1 shl 16)

  for fileName in walkFiles(dir / "*.pgn.zst"):
    for game in fileName.games:
      for entry in game.rawEntries(dataset = data.datasets.len):
        let numWritten =
          shardFiles[rng.rand(numShards - 1)].writeBuffer(addr entry, sizeof(entry))
        doAssert numWritten == sizeof(entry), "Failed to write to " & data.dir
        scoreCounts.inc (entry.score, entry.outcome)
        numEntries += 1
    echo fmt"Converted {fileName}, {numEntries} entries so far"

  for file in shardFiles:
    file.close()

  doAssert numEntries > 0, "No entries found in dataset " & dir

  let k = scoreCounts.optimalK
  echo fmt"Dataset {dir}: {numEntries} entries, " &
    fmt"k = {k:.4f} (score prediction error: {scoreCounts.scorePredictionError(k):.5f}), " &
    fmt"score target weight = {scoreTargetWeight}"

  data.datasets.add Dataset(k: k, scoreTargetWeight: scoreTargetWeight)
  data.numEntries += numEntries

proc loadShard(data: TrainingData, shard: int): seq[Entry] =
  let file = open(data.shardFileName(shard), bufSize = 1 shl 16)
  result = newSeqOfCap[Entry](file.getFileSize div sizeof(RawEntry))

  var entry: RawEntry
  while file.readBuffer(addr entry, sizeof(entry)) == sizeof(entry):
    let
      dataset = data.datasets[entry.dataset]
      scoreTarget = entry.score.float.winningProbability(dataset.k)
    result.add Entry(
      position: entry.position,
      outcome:
        (1.0 - dataset.scoreTargetWeight) * entry.outcome.float +
        dataset.scoreTargetWeight * scoreTarget,
    )
  file.close()

iterator shuffledShards*(data: TrainingData): seq[Entry] =
  ## Iterates over all entries in random order, one shard at a time.
  var shards: array[numShards, int]
  for i in 0 ..< numShards:
    shards[i] = i
  shards.shuffle

  for shard in shards:
    var entries = data.loadShard(shard)
    entries.shuffle
    yield entries

proc sample*(data: TrainingData, maxNumEntries: int): seq[Entry] =
  ## Returns the same random entries each time. The entries of a shard are ordered
  ## by game, but which entries are in a shard is random.
  for shard in 0 ..< numShards:
    if result.len >= maxNumEntries:
      break
    result.add data.loadShard(shard)
  result.setLen min(result.len, maxNumEntries)

proc error*(params: EvalParameters, data: openArray[Entry]): float =
  doAssert data.len > 0
  for entry in data:
    result += error(entry.outcome, entry.position.eval(params).winningProbability)
  result /= data.len.float

proc error*(params: EvalParameters, data: TrainingData): float =
  for entries in data.shuffledShards:
    if entries.len > 0:
      result += params.error(entries) * entries.len.float
  result /= data.len.float
