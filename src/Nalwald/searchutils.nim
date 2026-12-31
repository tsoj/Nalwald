import std/math
import types, piecevalues
import nimchess

#-------------- history heuristic --------------#

type
  HistoryArray = array[white .. black, array[pawn .. king, array[a1 .. h8, float]]]
  HistoryTable* = object
    table: HistoryArray

const maxHistoryTableValue = 135000.0

func newHistoryTable*(): HistoryTable =
  result = default(HistoryTable)

func halve(table: var HistoryArray, color: Color) =
  for piece in pawn .. king:
    for square in a1 .. h8:
      table[color][piece][square] /= 2.0

func update*(
    historyTable: var HistoryTable,
    pos: Position,
    move: Move,
    depth: Effort,
    raisedAlpha: bool,
) =
  if move.isTactical:
    return

  let
    moved = move.moved(pos)
    color = pos.us

  doAssert moved in pawn .. king, "Is move a noMove? " & $(move == noMove)

  func add(table: var HistoryArray, addition: float) =
    template entry(): auto =
      table[color][moved][move.target]

    entry = clamp(entry + addition, -maxHistoryTableValue, maxHistoryTableValue)

    if entry.abs >= maxHistoryTableValue:
      table.halve(color)

  let addition = (if raisedAlpha: 1.0 else: -1.0 / 24.0) * depth ^ 2

  historyTable.table.add(addition)

func get*(historyTable: HistoryTable, pos: Position, move: Move): -1.0 .. 1.0 =
  let moved = move.moved(pos)
  historyTable.table[pos.us][moved][move.target] / maxHistoryTableValue

#-------------- other stuff --------------#

func mvvlva*(move: Move, pos: Position): Value =
  move.captured(pos).value + move.promoted.value -
    min(queen.value, move.moved(pos).value) / 10.0
