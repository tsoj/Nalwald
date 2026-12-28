import nimchess

import types

#!fmt: off
func value*(piece: Piece): Value =
  const table = [pawn: 0.55532175.Value, knight: 1.9012789.Value, bishop: 2.045151.Value, rook: 2.8037915.Value, queen: 28.339148.Value, king: valueCheckmate, noPiece: 0.Value]
  table[piece]
#!fmt: on
