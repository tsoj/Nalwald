import std/math
import types, piecevalues, searchpos
import nimchess

#-------------- correction heuristic --------------#

type CorrHistory* = seq[array[white .. black, float]]

func newCorrHistory*(): CorrHistory =
  newSeq[array[white .. black, float]](65536)

func update*(
    corrHistory: var CorrHistory,
    pos: SearchPos,
    staticEval: Value,
    searchEval: Value,
    nodeType: NodeType,
    depth: Effort,
) =
  if (nodeType == allNode and searchEval >= staticEval) or
      (nodeType == cutNode and searchEval <= staticEval) or
      searchEval.abs >= valueCheckmate or pos.inCheck(pos.us):
    return

  let
    index = pos.pawnKey mod corrHistory.len.ZobristKey
    weight = min(depth + 1.0, 16.0)
    decay = 1.0 - weight / 256.0

  template entry(): auto =
    corrHistory[index][pos.us]

  entry *= decay
  entry += (1.0 - decay) * (searchEval - staticEval)

func getCorrEval*(corrHistory: CorrHistory, pos: SearchPos, rawEval: Value): Value =
  let index = pos.pawnKey mod corrHistory.len.ZobristKey
  rawEval + corrHistory[index][pos.us] / 2.0

#-------------- history heuristic --------------#

type
  HistoryArray = array[white .. black, array[pawn .. king, array[a1 .. h8, float]]]
  HistoryTable* {.requiresInit.} = object
    table: HistoryArray
    counterTable: ref array[pawn .. king, array[a1 .. h8, HistoryArray]]

const maxHistoryTableValue = 135000.0

func newHistoryTable*(): HistoryTable =
  HistoryTable(
    table: default(HistoryArray),
    # allocating this on the heap, as it is too big for the stack
    counterTable: new array[pawn .. king, array[a1 .. h8, HistoryArray]],
  )

func halve(table: var HistoryArray, color: Color) =
  for piece in pawn .. king:
    for square in a1 .. h8:
      table[color][piece][square] /= 2.0

func update*(
    historyTable: var HistoryTable,
    pos: SearchPos,
    move: Move,
    depth: Effort,
    raisedAlpha: bool,
) =
  if move.isTactical:
    return

  let
    moved = move.moved
    color = pos.us
    previous = pos.previousMove

  doAssert moved in pawn .. king, "Is move a noMove? " & $(move == noMove)
  doAssert historyTable.counterTable != nil

  func add(table: var HistoryArray, addition: float) =
    template entry(): auto =
      table[color][moved][move.target]

    if (entry >= 0) != (addition >= 0):
      entry *= 0.949

    entry = clamp(entry + addition, -maxHistoryTableValue, maxHistoryTableValue)

    if entry.abs >= maxHistoryTableValue:
      table.halve(color)

  let addition = (if raisedAlpha: 1.0 else: -1.0 / 24.0) * depth ^ 2

  historyTable.table.add(addition)

  if previous.moved in pawn .. king and previous.target in a1 .. h8:
    historyTable.counterTable[][previous.moved][previous.target].add(addition * 85.0)

func get*(historyTable: HistoryTable, pos: SearchPos, move: Move): -1.0 .. 1.0 =
  let
    moved = move.moved
    previous = pos.previousMove

  var sum = historyTable.table[pos.us][moved][move.target]

  if previous.moved in pawn .. king and previous.target in a1 .. h8:
    sum +=
      historyTable.counterTable[][previous.moved][previous.target][pos.us][moved][
        move.target
      ]

  sum / (2 * maxHistoryTableValue)

#-------------- killer heuristic --------------#

type KillerTable* = object
  table: array[0 .. maxPly, Move]

func update*(killerTable: var KillerTable, height: Ply, move: Move) =
  if move.isTactical:
    return

  killerTable.table[height] = move

func get*(killerTable: KillerTable, height: Ply): Move =
  killerTable.table[height]

#-------------- other stuff --------------#

func mvvlva*(move: Move): Value =
  move.captured.value + move.promoted.value - min(queen.value, move.moved.value) / 10.0
