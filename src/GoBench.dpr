program GoBench;
{ 引擎基准测试: 模拟速度、自对弈、对随机对手胜率 }
{$APPTYPE CONSOLE}
{$R-}{$Q-}{$H+}

uses
  SysUtils, Math, StrUtils, Classes, GoCore, GoUtil, GoEngine;

procedure BenchPlayouts;
var
  b: TBoard;
  e: TMctsEngine;
  cfg: TEngineConfig;
  t0, dt: Double;
  mv: Integer;
begin
  Writeln;
  Writeln('== 搜索速度 (9 路) ==');
  begin
    var bb: TBoard;
    var ee: TMctsEngine;
    var cc: TEngineConfig;
    bb := TBoard.Create(9, 6.5);
    cc := DefaultConfig;
    ee := TMctsEngine.Create(bb, cc);
    Writeln(Format('  空盘模拟: %.0f 次/秒', [ee.BenchPlayouts(2000)]));
    // 摆 20 手随机子后再测
    begin
      var k: Integer;
      var rr: TRand;
      rr := TRand.Create(5);
      for k := 1 to 20 do
      begin
        var lm: TIntArr;
        lm := bb.LegalMoves(True);
        if Length(lm) > 0 then bb.Play(lm[rr.Next(Length(lm))]);
      end;
      rr.Free;
    end;
    Writeln(Format('  中盘模拟: %.0f 次/秒', [ee.BenchPlayouts(2000)]));
    ee.Free; bb.Free;
  end;
  b := TBoard.Create(9, 6.5);
  cfg := DefaultConfig;
  cfg.Sims := 4000;
  e := TMctsEngine.Create(b, cfg);
  try
    t0 := NowSec;
    mv := e.GenMove;
    dt := NowSec - t0;
    Writeln(Format('  4000 次模拟: %.2f 秒 -> %.0f 模拟/秒, 首手 %s',
      [dt, 4000 / dt, b.CoordToStr(mv)]));
    Writeln(Format('    下降 %.3fs  展开 %.3fs  模拟 %.3fs  更新 %.3fs',
      [e.FTimeDescent, e.FTimeExpand, e.FTimePlayout, e.FTimeUpdate]));
    b.Play(mv);
    e.ResetTree;
    cfg.Sims := 4000;
    e.Config := cfg;
    t0 := NowSec;
    mv := e.GenMove;
    dt := NowSec - t0;
    Writeln(Format('  第二手 4000 次模拟: %.2f 秒 -> %.0f 模拟/秒, 着法 %s',
      [dt, 4000 / dt, b.CoordToStr(mv)]));
  finally
    e.Free;
    b.Free;
  end;
end;

function PlayGame(cfgB, cfgW: TEngineConfig; size: Integer; komi: Double;
  randomWhite: Boolean; var moves: Integer): Integer;
var
  b: TBoard;
  eb, ew: TMctsEngine;
  mv, i: Integer;
  legal: TIntArr;
  rnd: TRand;
  turn: Byte;
begin
  b := TBoard.Create(size, komi);
  eb := TMctsEngine.Create(b, cfgB);
  ew := TMctsEngine.Create(b, cfgW);
  rnd := TRand.Create(99 + moves);
  moves := 0;
  try
    while (b.Passes < 2) and (moves < 500) do
    begin
      turn := b.ToMove;
      if randomWhite and (turn = BWhite) then
      begin
        legal := b.LegalMoves(True);
        if Length(legal) = 0 then mv := PassMove
        else mv := legal[rnd.Next(Length(legal))];
      end
      else if turn = BBlack then
      begin
        eb.ResetTree;
        mv := eb.GenMove;
      end
      else
      begin
        ew.ResetTree;
        mv := ew.GenMove;
      end;
      if mv = ResignMove then
      begin
        if turn = BBlack then Exit(-1) else Exit(1);
      end;
      b.Play(mv);
      Inc(moves);
    end;
    begin
      var ba, wa: Integer;
      Result := Round(b.Score(ba, wa));
    end;
  finally
    eb.Free; ew.Free; b.Free; rnd.Free;
  end;
end;

procedure SelfPlay;
var
  cfg: TEngineConfig;
  b: TBoard;
  e: TMctsEngine;
  mv: Integer;
  n: Integer;
  t0: Double;
begin
  Writeln;
  Writeln('== 9 路自对弈 (每手 3000 模拟) ==');
  b := TBoard.Create(9, 6.5);
  cfg := DefaultConfig;
  cfg.Sims := 3000;
  cfg.Seed := 4242;
  e := TMctsEngine.Create(b, cfg);
  try
    t0 := NowSec;
    n := 0;
    while (b.Passes < 2) and (n < 200) do
    begin
      mv := e.GenMove;
      if mv = ResignMove then
      begin
        Writeln('  认输 (第 ', n, ' 手), 胜率 ', Format('%.3f', [e.WinRate]));
        Break;
      end;
      Write(b.CoordToStr(mv), ' ');
      if (n mod 12) = 11 then Writeln;
      if not b.Play(mv) then
      begin
        Writeln('!! 非法着法 ', b.CoordToStr(mv));
        Break;
      end;
      e.Advance(mv);
      Inc(n);
    end;
    Writeln;
    Writeln(b.BoardString);
    Writeln('  结果: ', b.ScoreString);
    Writeln(Format('  用时 %.1f 秒', [NowSec - t0]));
  finally
    e.Free;
    b.Free;
  end;
end;

procedure VsRandom;
var
  cfg: TEngineConfig;
  g, w, moves, r: Integer;
  t0: Double;
begin
  Writeln;
  Writeln('== 9 路: MCTS(2000) 执黑 vs 随机合法着法 (10 局) ==');
  cfg := DefaultConfig;
  cfg.Sims := 2000;
  cfg.Seed := 7;
  w := 0;
  t0 := NowSec;
  for g := 1 to 10 do
  begin
    r := PlayGame(cfg, cfg, 9, 6.5, True, moves);
    if r > 0 then Inc(w);
    Writeln(Format('  第 %2d 局: %s (黑胜 %+.1f 目, %d 手)', [g,
      IfThen(r > 0, '黑胜', '白胜'), r * 1.0, moves]));
  end;
  Writeln(Format('  黑胜 %d/10, 平均每局 %.1f 秒', [w, (NowSec - t0) / 10]));
end;

begin
  BenchPlayouts;
  SelfPlay;
  VsRandom;
end.
