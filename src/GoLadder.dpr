program ladder;
{$APPTYPE CONSOLE}
{ 引擎对引擎: 不同模拟次数互相对局, 检验搜索量是否真的带来棋力 }
uses SysUtils, StrUtils, GoCore, GoUtil, GoEngine;

var
  simsA, simsB, games, i, mv, winsA: Integer;
  b: TBoard;
  e: TMctsEngine;
  cfgA, cfgB: TEngineConfig;
  lm: TIntArr;
  aIsBlack: Boolean;
  sc: Double;
  mvLog: string;

begin
  simsA := StrToIntDef(ParamStr(1), 2000);
  simsB := StrToIntDef(ParamStr(2), 8000);
  games := StrToIntDef(ParamStr(3), 10);
  cfgA := DefaultConfig;
  cfgA.Sims := simsA;
  cfgA.ExploreC := StrToFloatDef(ParamStr(4), cfgA.ExploreC);
  if ParamStr(7) = 'bin' then cfgA.CenterValue := False;
  cfgB := DefaultConfig;
  cfgB.Sims := simsB;
  cfgB.ExploreC := StrToFloatDef(ParamStr(5), cfgB.ExploreC);
  winsA := 0;
  for i := 1 to games do
  begin
    b := TBoard.Create(9, 6.5);
    aIsBlack := (i mod 2) = 1;
    mv := 0;
    mvLog := '';
    while (not b.GameOver) and (mv < 162) do
    begin
      if (b.ToMove = BBlack) = aIsBlack then
        cfgA.Seed := 100000 + i * 1000 + mv
      else
        cfgB.Seed := 900000 + i * 1000 + mv;
      if (b.ToMove = BBlack) = aIsBlack then
        e := TMctsEngine.Create(b, cfgA)
      else
        e := TMctsEngine.Create(b, cfgB);
      try
        mv := e.GenMove;
      finally
        e.Free;
      end;
      if mv = ResignMove then Break;
      if mvLog <> '' then mvLog := mvLog + ' ';
      mvLog := mvLog + b.CoordToStr(mv);
      if not b.Play(mv) then b.Play(PassMove);
    end;
    sc := b.AreaDiff - b.Komi;
    if (aIsBlack and (sc > 0)) or ((not aIsBlack) and (sc < 0)) then Inc(winsA);
    Write(Format('  第 %2d 局: A(%d)执%s vs B(%d), 黑-白 %s%.1f -> %s', [i, simsA,
      IfThen(aIsBlack, '黑', '白'), simsB, IfThen(sc > 0, '+', ''), Abs(sc),
      IfThen(((aIsBlack and (sc > 0)) or ((not aIsBlack) and (sc < 0))), 'A 胜', 'B 胜')]));
    if ParamStr(6) = 'show' then Writeln(#13#10'    ', mvLog) else Writeln;
    b.Free;
  end;
  Writeln;
  Writeln(Format('%d 模拟 vs %d 模拟: A 胜 %d/%d (%.0f%%)', [simsA, simsB, winsA, games,
    winsA * 100 / games]));
end.
