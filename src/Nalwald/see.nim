import nimchess

import types, piecevalues

const orderedPieces = (pawn, knight, bishop, rook, queen, king)

static:
  # Static exchange evaluation always recaptures with the first attacker in
  # `orderedPieces`, so that needs to be the least valuable one.
  var previousValue = -Inf.Value
  for piece in orderedPieces.fields:
    doAssert piece.value > previousValue
    previousValue = piece.value

func see(position: var Position, target: Square, victim: Piece, us: Color): Value =
  ## Best material gain for `us` when capturing `victim` on `target`, or 0 if
  ## not capturing is better.
  let attackers = position.attackers(us, target)
  for piece in orderedPieces.fields:
    let attack = position[piece, us] and attackers
    if not empty attack:
      position.removePiece(us, piece, attack.toSquare)

      var
        collected = victim.value
        newVictim = piece

      if piece == pawn and target notin a2 .. h7:
        newVictim = queen
        collected += queen.value - pawn.value

      return max(0.Value, collected - position.see(target, newVictim, us.opposite))
  0.Value

func see*(move: Move, position: Position): Value =
  ## Static exchange evaluation: material balance of `move` after all profitable
  ## recaptures on the target square, from the perspective of the moving side.
  if move.isCastling:
    # The target is our own rook's square, so there is nothing to exchange.
    return 0.Value

  let
    us = position.us
    enemy = position.enemy
    target = move.target
    moved = move.moved(position)
    promoted = move.promoted

  result = move.captured(position).value

  var
    position = position
    currentVictim = moved

  position.removePiece(us, moved, move.source)

  if move.isEnPassantCapture:
    position.removePiece(enemy, pawn, target.up(enemy))
  elif promoted != noPiece:
    result += promoted.value - pawn.value
    currentVictim = promoted

  result -= position.see(target, currentVictim, enemy)
