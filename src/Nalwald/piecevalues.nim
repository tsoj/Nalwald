import nimchess

import types

#!fmt: off
func value*(piece: Piece): Value =
  const table = [pawn: 0.4663445.Value, knight: 1.3059659.Value, bishop: 1.4548943.Value, rook: 2.068312.Value, queen: 3.8046932.Value, king: valueCheckmate, noPiece: 0.Value]
  table[piece]
#!fmt: on
