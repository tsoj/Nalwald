import unittest

import nimchess

import Nalwald/[zobristkey, rootsearch]
import testdata/examplefens

suite "Zobrist Key Tests":
  test "Zobrist key uniqueness across all example fens":
    for fen1 in someFens:
      for fen2 in someFens:
        let
          p1 = fen1.toPosition(suppressWarnings = true)
          p2 = fen2.toPosition(suppressWarnings = true)

        check (p1 == p2) == (p1.zobristKey == p2.zobristKey)

  test "Key changes with position changes":
    let baseFen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    let basePosition = baseFen.toPosition

    # Test that different side to move produces different key
    let differentSideFen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - 0 1"
    let differentSidePosition = differentSideFen.toPosition
    check basePosition.zobristKey != differentSidePosition.zobristKey

  test "En passant affects Zobrist key":
    let noEnPassantFen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    let withEnPassantFen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1"

    let pos1 = noEnPassantFen.toPosition
    let pos2 = withEnPassantFen.toPosition

    check pos1.zobristKey != pos2.zobristKey

  test "Castling rights affect Zobrist key":
    let withCastlingFen = "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1"
    let noCastlingFen = "r3k2r/8/8/8/8/8/8/R3K2R w - - 0 1"

    let pos1 = withCastlingFen.toPosition
    let pos2 = noCastlingFen.toPosition

    check pos1.zobristKey != pos2.zobristKey

  test "Pawn keys are equal exactly when the pawns are equal":
    func pawns(position: Position): array[white .. black, Bitboard] =
      [position[white, pawn], position[black, pawn]]

    for fen1 in someFens:
      for fen2 in someFens:
        let
          p1 = fen1.toPosition(suppressWarnings = true)
          p2 = fen2.toPosition(suppressWarnings = true)

        check (p1.pawns == p2.pawns) == (p1.pawnKey == p2.pawnKey)

  test "Only pawns affect the pawn key":
    let position = "r3k2r/pp3ppp/8/3pP3/8/8/PPP2PPP/R3K2R w KQkq d6 0 1".toPosition

    for fen in [
      "r3k2r/pp3ppp/8/3pP3/8/8/PPP2PPP/R3K2R b KQkq - 0 1", # side to move
      "r3k2r/pp3ppp/8/3pP3/8/8/PPP2PPP/R3K2R w KQkq - 0 1", # en passant
      "r3k2r/pp3ppp/8/3pP3/8/8/PPP2PPP/R3K2R w - d6 0 1", # castling rights
      "1n2k1q1/pp3ppp/8/3pP3/8/8/PPP2PPP/2B1K1N1 w - - 0 1", # other pieces
    ]:
      check fen.toPosition.zobristKey != position.zobristKey
      check fen.toPosition.pawnKey == position.pawnKey

    for fen in [
      "r3k2r/pp3ppp/8/3pP3/8/7P/PPP2PP1/R3K2R w KQkq - 0 1", # moved pawn
      "r3k2r/pp3ppp/8/4P3/8/8/PPP2PPP/R3K2R w KQkq - 0 1", # missing pawn
      "r3k2r/pp3ppp/8/3Pp3/8/8/PPP2PPP/R3K2R w KQkq - 0 1", # swapped pawn colors
    ]:
      check fen.toPosition.pawnKey != position.pawnKey
