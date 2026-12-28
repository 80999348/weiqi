program GoDebug;
{ 逐步校验: 增量维护的链/气状态 vs 从棋子重建的链/气状态 }
{$APPTYPE CONSOLE}
{$R-}{$Q-}{$H+}

uses
  SysUtils, Math, Classes, GoCore, GoUtil;

var
  b, chk: TBoard;
  hist: array of Integer;
  nHist: Integer;

procedure Push(p: Integer);
begin
  if nHist >= Length(hist) then SetLength(hist, nHist + 256);
  hist[nHist] := p; Inc(nHist);
end;

procedure DumpHist;
var
  i: Integer;
begin
  Writeln('--- 着法序列 ---');
  for i := 0 to nHist - 1 do
  begin
    Write(b.CoordToStr(hist[i]), ' ');
    if (i mod 16) = 15 then Writeln;
  end;
  Writeln;
end;

var
  st: TBoardState;

function Validate: Boolean;
var
  i, bad: Integer;
  la, lb: Integer;
begin
  Result := True;
  b.SaveState(st);
  chk.LoadState(st);
  bad := 0;
  var msg: string;
  msg := b.CheckIntegrity;
  if msg <> '' then
  begin
    Writeln('  完整性错误: ', msg);
    Writeln(b.BoardString);
    DumpHist;
    Exit(False);
  end;
  for i := 0 to MaxPts - 1 do
  begin
    if b.StoneAt(i) = BEmpty then Continue;
    la := b.GroupLiberties(i);
    lb := chk.GroupLiberties(i);
    if la <> lb then
    begin
      Inc(bad);
      if bad <= 6 then
        Writeln(Format('  不一致 %s: 增量气=%d 重建气=%d', [b.CoordToStr(i), la, lb]));
    end;
  end;
  if bad > 0 then
  begin
    Writeln('  共 ', bad, ' 处不一致');
    Writeln(b.BoardString);
    DumpHist;
    Exit(False);
  end;
end;

var
  seed, g, moves, p: Integer;
  legal: TIntArr;
  rnd: TRand;
  done: Boolean;
begin
  b := TBoard.Create(9, 6.5);
  chk := TBoard.Create(9, 6.5);
  rnd := TRand.Create(2024);
  done := False;
  for g := 1 to 200 do
  begin
    b.Reset;
    nHist := 0;
    moves := 0;
    while (b.Passes < 2) and (moves < 300) do
    begin
      legal := b.LegalMoves(True);
      if Length(legal) = 0 then
      begin
        b.Play(PassMove); Push(PassMove); Inc(moves); Continue;
      end;
      p := legal[rnd.Next(Length(legal))];
      if not b.Play(p) then
      begin
        Writeln('非法着点被接受: ', b.CoordToStr(p));
        done := True; Break;
      end;
      Push(p); Inc(moves);
      Writeln('game ', g, ' move ', moves, ' ', b.CoordToStr(p));
      Flush(Output);
      if not Validate then
      begin
        Writeln('局号 ', g, ' 第 ', moves, ' 手出问题');
        done := True; Break;
      end;
    end;
    if done then Break;
  end;
  if not done then Writeln('200 局全部一致');
end.
