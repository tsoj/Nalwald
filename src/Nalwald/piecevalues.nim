import nimchess

import types

#!fmt: off
func value*(piece: Piece): Value =
  const table = [pawn: 0.4905577.Value, knight: 1.473103.Value, bishop: 1.6253268.Value, rook: 2.3099341.Value, queen: 5.5802565.Value, king: valueCheckmate, noPiece: 0.Value]
  table[piece]
#!fmt: on
