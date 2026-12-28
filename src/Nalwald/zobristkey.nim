import nimchess
import types
import std/random

const
  allZobristBitmasks = block:
    var
      randState = initRand(8767128)
      pieceBitmasks:
        array[white .. black, array[pawn .. king, array[a1 .. h8, ZobristKey]]]
      sideToMoveBitmasks: array[white .. black, ZobristKey]
      rookSourceBitmasks: array[Square, ZobristKey]

    for color in white .. black:
      for piece in pawn .. king:
        for square in a1 .. h8:
          pieceBitmasks[color][piece][square] = randState.next()

    for bitmask in sideToMoveBitmasks.mitems:
      bitmask = randState.next()

    for bitmask in rookSourceBitmasks.mitems:
      bitmask = randState.next()

    (
      pieces: pieceBitmasks,
      sideToMove: sideToMoveBitmasks,
      rookSource: rookSourceBitmasks,
    )

  zobristPieceBitmasks* = allZobristBitmasks.pieces
  zobristSideToMoveBitmasks* = allZobristBitmasks.sideToMove
  rookSourceBitmasks* = allZobristBitmasks.rookSource

func keyChanges*(oldPos, newPos: Position): tuple[zobristKey, pawnKey: ZobristKey] =
  ## Get the zobristKey that, when xor-ed with it, turns the zobristKey
  ## of `oldPos` into the zobristKey of `newPos`
  result.zobristKey =
    zobristSideToMoveBitmasks[oldPos.us] xor zobristSideToMoveBitmasks[newPos.us] xor
    oldPos.enPassantTarget.ZobristKey xor newPos.enPassantTarget.ZobristKey

  for color in white .. black:
    for piece in pawn .. king:
      for square in oldPos[color, piece] xor newPos[color, piece]:
        let bitmask = zobristPieceBitmasks[color][piece][square]
        result.zobristKey = result.zobristKey xor bitmask
        if piece == pawn:
          result.pawnKey = result.pawnKey xor bitmask

    for side in queenside .. kingside:
      result.zobristKey =
        result.zobristKey xor rookSourceBitmasks[oldPos.rookSource[color][side]] xor
        rookSourceBitmasks[newPos.rookSource[color][side]]

func zobristKey*(position: Position): ZobristKey =
  keyChanges(default(Position), position).zobristKey

func pawnKey*(position: Position): ZobristKey =
  keyChanges(default(Position), position).pawnKey
