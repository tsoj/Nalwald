import nimchess

import types, evalparams, piecevalues, zobristkey, searchpos

import std/[times, strformat, random, math, os, macros]

func winningProbability*(x: float, k: float = 1.0): float =
  1.0 / (1.0 + exp(-(k * x)))

func winningProbabilityDerivative(x: float, k: float = 1.0): float =
  let p = winningProbability(x, k)
  k * p * (1.0 - p)

func error*(outcome, estimate: float): float =
  (outcome - estimate) ^ 2

func errorDerivative(outcome, estimate: float): float =
  2.0 * (outcome - estimate)

func gamePhase(position: Position): float =
  clamp(position.occupancy.countSetBits - 2, 0, 30).float / 30.0

type
  Gradient {.requiresInit.} = object
    gradient: ptr EvalParameters
    g: Value
    gamePhaseFactor: Value

  EvalValue {.requiresInit.} = object
    params: ptr EvalParameters
    whitePerspectiveScore: ptr array[2, Value]

  EvalState = Gradient or EvalValue

macro getParameter(structName, parameter: untyped): untyped =
  let s = $structName.toStrLit & "." & $parameter.toStrLit
  parseExpr(s)

template addValue(evalState: EvalState, parameter: untyped) =
  when evalState is Gradient:
    getParameter(evalState.gradient[][1], parameter) +=
      evalState.g * evalState.gamePhaseFactor
    getParameter(evalState.gradient[][0], parameter) +=
      evalState.g * (1.0 - evalState.gamePhaseFactor)
  else:
    static:
      doAssert evalState is EvalValue
    for phase {.inject.} in 0 .. 1:
      let value = getParameter(evalState.params[][phase], parameter)
      evalState.whitePerspectiveScore[phase] += value

type PawnHashEntry = object
  key: ZobristKey
  value: array[2, Value]

# Thread local variable, so it doesn't need to be protected against concurrent access
var pawnHashTable {.threadvar.}: array[32768, PawnHashEntry]

template addHashed(
    evalState: EvalValue, hashKey: ZobristKey, entryState, addValues: untyped
) =
  ## Adds the values that `addValues` adds to `entryState`, but only runs it if
  ## the result isn't already stored in the pawn hash table.
  {.cast(noSideEffect).}:
    let
      key = hashKey
      entry = addr pawnHashTable[key mod pawnHashTable.len.ZobristKey]

    if entry.key != key:
      entry[] = PawnHashEntry(key: key)

      let entryState =
        EvalValue(params: evalState.params, whitePerspectiveScore: addr entry.value)

      # `addValues` is a program that adds stuff to `entryState`
      addValues

    for phase in 0 .. 1:
      evalState.whitePerspectiveScore[phase] += entry.value[phase]

func addPawnPairs(
    evalState: EvalState, pos: Position, color: Color, piece: Piece, square: Square
) =
  for pawnMode, (pawnColor1, pawnColor2) in [
    (white, white), (black, black), (white, black)
  ].pairs:
    for pawnSquare1 in pos[pawn, pawnColor1]:
      for pawnSquare2 in pos[pawn, pawnColor2]:
        if pawnColor1 == pawnColor2 and pawnSquare2 > pawnSquare1:
          continue

        evalState.addValue pawnPsqt[color][piece][square][pawnMode][pawnSquare1][
          pawnSquare2
        ]

func evalForWhite(
    pos: Position, evalState: EvalState, pawnHashKey: ZobristKey or tuple[] = ()
) =
  assert pos.us == white, "White must be the player to move"

  for piece in pawn .. king:
    for color in white .. black:
      for square in pos[piece, color]:
        for otherColor in white .. black:
          let kingSquare = pos[king, otherColor].toSquare
          evalState.addValue kingPsqt[color][piece][square][otherColor][kingSquare]

        if piece != pawn:
          when pawnHashKey is ZobristKey:
            let key = pawnHashKey xor zobristPieceBitmasks[color][piece][square]

            evalState.addHashed(key, entryState):
              entryState.addPawnPairs(pos, color, piece, square)
          else:
            evalState.addPawnPairs(pos, color, piece, square)

func evalForWhite(
    pos: Position, params: EvalParameters, pawnHashKey: ZobristKey or tuple[] = ()
): Value =
  assert pos.us == white, "White must be the player to move"

  var value = default(array[2, Value])
  let evalValue = EvalValue(params: addr params, whitePerspectiveScore: addr value)

  pos.evalForWhite(evalValue, pawnHashKey)

  let phase = pos.gamePhase
  value[1] * phase + value[0] * (1.0 - phase)

func eval*(
    pos: Position, params: EvalParameters, pawnHashKey: ZobristKey or tuple[] = ()
): Value =
  let pos = if pos.us == black: pos.mirrorVertically else: pos
  pos.evalForWhite(params, pawnHashKey)

func eval*(pos: Position): Value =
  pos.eval(defaultEvalParameters)

func eval*(searchPos: SearchPos): Value =
  ## Same as `searchPos.pos.eval`, but faster by using the pawn hash table.
  searchPos.pos.eval(
    defaultEvalParameters,
    # `pawnKey` is only correct before the position gets mirrored for black in `eval`
    # To distinguish if the pawn key is for the mirrored version or for the unmirrored one
    # we xor with the side to move mask
    pawnHashKey = searchPos.pawnKey xor zobristSideToMoveBitmasks[searchPos.us],
  )

func addGradient*(
    params: var EvalParameters, lr: float, position: Position, outcome: float
) =
  let currentValue = position.evalForWhite(params)
  var currentGradient = Gradient(
    gamePhaseFactor: position.gamePhase,
    g:
      errorDerivative(outcome, currentValue.winningProbability) *
      currentValue.winningProbabilityDerivative * lr,
    gradient: addr params,
  )
  position.evalForWhite(currentGradient)
