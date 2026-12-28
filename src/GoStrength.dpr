program strength;
{$APPTYPE CONSOLE}
{ 引擎强度测试: MCTS 引擎 vs 随机合法着法 }
uses SysUtils, StrUtils, GoCore, GoUtil, GoEngine;

var
  cfg: TEngineConfig;
  wins, games, i, mv, sims, nMoves: Integer;
  badPass: Integer;
  b: TBoard;
  e: TMctsEngine;
  rnd: TRand;
  lm: TIntArr;
  engineIsBlack: Boolean;
  blackScore: Double;
  margins: Double;
  moveLog: string;
  showGame: Boolean;

begin
  sims := StrToIntDef(ParamStr(1), 2000);
  games := StrToIntDef(ParamStr(2), 20);
  showGame := ParamStr(3) = 'show';
  rnd := TRand.Create(2024);
  wins := 0;
  margins := 0;
  cfg := DefaultConfig;
  cfg.Sims := sims;
  if ParamCount >= 4 then cfg.ExploreC := StrToFloat(ParamStr(4));
  for i := 1 to games do
  begin
    b := TBoard.Create(9, 6.5);
    engineIsBlack := (i mod 2) = 1;
    e := nil;
    moveLog := '';
    mv := 0;
    nMoves := 0;
    badPass := 0;
    try
      while (not b.GameOver) and (nMoves < 162) do
      begin
        if (b.ToMove = BBlack) = engineIsBlack then
        begin
          e.Free;
          e := TMctsEngine.Create(b, cfg);   // 每手重建引擎(与界面一致)
          mv := e.GenMove;
          if mv = ResignMove then Break;
          if (mv = PassMove) and (Length(b.LegalMoves(False)) > 0) then Inc(badPass);
        end
        else
        begin
          lm := b.LegalMoves(True);
          if Length(lm) = 0 then mv := PassMove
          else mv := lm[rnd.Next(Length(lm))];
        end;
        if moveLog <> '' then moveLog := moveLog + ' ';
        moveLog := moveLog + b.CoordToStr(mv);
        if not b.Play(mv) then b.Play(PassMove);
        Inc(nMoves);
      end;
      blackScore := b.AreaDiff - b.Komi;
      if engineIsBlack then
      begin
        if blackScore > 0 then Inc(wins);
        margins := margins + blackScore;
      end
      else
      begin
        if blackScore < 0 then Inc(wins);
        margins := margins - blackScore;
      end;
      Write(Format('  第 %2d 局 引擎执%s  %d 手  黑-白 %s%.1f  乱弃着 %d', [i,
        IfThen(engineIsBlack, '黑', '白'), nMoves,
        IfThen(blackScore > 0, '+', ''), Abs(blackScore), badPass]));
      if (i mod 2) = 0 then Writeln else Writeln;
      if showGame then Writeln('    ', moveLog);
    finally
      e.Free;
      b.Free;
    end;
  end;
  Writeln;
  Writeln(Format('每手 %d 次模拟, %d 局: 引擎胜 %d 局 (%.0f%%), 平均胜差 %+.1f 目',
    [sims, games, wins, wins * 100 / games, margins / games]));
end.
