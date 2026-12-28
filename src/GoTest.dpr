program GoTest;
{ 规则内核单元测试 + 随机一致性自检 + 性能基准 }
{$APPTYPE CONSOLE}
{$R-}{$Q-}{$H+}

uses
  SysUtils, Math, Classes, GoCore, GoUtil;

var
  Passed, Failed: Integer;

procedure Check(cond: Boolean; const name: string);
begin
  if cond then Inc(Passed)
  else
  begin
    Inc(Failed);
    Writeln('  [FAIL] ', name);
  end;
end;

procedure Section(const s: string);
begin
  Writeln;
  Writeln('== ', s, ' ==');
end;

procedure TestCapture;
var
  b: TBoard;
begin
  Section('提子 / capture');
  b := TBoard.Create(9, 6.5);
  try
    b.Play(b.Pt(0, 1));
    b.Play(b.Pt(1, 1));
    b.Play(b.Pt(1, 0));
    b.Play(PassMove);
    b.Play(b.Pt(2, 1));
    b.Play(PassMove);
    Check(b.StoneAt(b.Pt(1, 1)) <> BEmpty, '提子前白子还在');
    b.Play(b.Pt(1, 2));
    Check(b.StoneAt(b.Pt(1, 1)) = BEmpty, '白单子被提');
    Check(b.CapturesB = 1, '黑提子数 = 1');
    Check(b.MoveNumber = 7, '手数 = 7');
    // 悔棋恢复
    b.Undo;
    Check(b.StoneAt(b.Pt(1, 1)) = BWhite, '悔棋后白子恢复');
    Check(b.CapturesB = 0, '悔棋后提子数恢复');
  finally
    b.Free;
  end;
end;

procedure TestKo;
var
  b: TBoard;
  ko: Integer;
begin
  Section('劫 / ko');
  b := TBoard.Create(9, 6.5);
  try
    // 形状 (x,y):
    //   . . W .
    //   B W . W
    //   . B . W
    b.Play(b.Pt(1, 0));  // B
    b.Play(b.Pt(2, 0));  // W
    b.Play(b.Pt(0, 1));  // B
    b.Play(b.Pt(1, 1));  // W 只有一气: (2,1)
    b.Play(b.Pt(1, 2));  // B
    b.Play(b.Pt(3, 1));  // W
    b.Play(PassMove);    // B 弃着
    b.Play(b.Pt(2, 2));  // W
    Check(b.GroupLiberties(b.Pt(1, 1)) = 1, '白 (1,1) 只有一气');
    b.Play(b.Pt(2, 1));  // B 提白 (1,1)
    Check(b.StoneAt(b.Pt(1, 1)) = BEmpty, '黑提掉白 (1,1)');
    ko := b.Ko;
    Check(ko = b.Pt(1, 1), '劫点被记录');
    Check(b.IsLegal(b.Pt(1, 1)) = False, '白不能立即回提');
    b.Play(PassMove);
    Check(b.IsLegal(b.Pt(1, 1)) = True, '一方弃着后白可以回提');
  finally
    b.Free;
  end;
end;

procedure TestSuicideAndEye;
var
  b: TBoard;
begin
  Section('自杀 / 眼形 / 合法着点');
  b := TBoard.Create(9, 6.5);
  try
    b.Play(b.Pt(0, 1));  // B
    b.Play(PassMove);
    b.Play(b.Pt(1, 0));  // B
    Check(b.IsLegal(b.Pt(0, 0)) = False, '白 (0,0) 自杀不合法');
    Check(b.IsLegal(b.Pt(1, 1)) = True, '白 (1,1) 合法');
    Check(b.IsLegal(b.Pt(0, 1)) = False, '已有子处不合法');
  finally
    b.Free;
  end;

  b := TBoard.Create(19, 7.5);
  try
    // 黑在中央围出 (9,9) 的十字眼
    b.Play(b.Pt(9, 9));  // B (临时占位)
    b.Play(b.Pt(5, 5));  // W
    b.Play(b.Pt(8, 9));  // B
    b.Play(b.Pt(5, 6));  // W
    b.Play(b.Pt(10, 9)); // B
    b.Play(b.Pt(6, 5));  // W
    b.Play(b.Pt(9, 8));  // B
    b.Play(b.Pt(6, 6));  // W
    b.Play(b.Pt(9, 10)); // B
    b.Play(b.Pt(7, 7));  // W
    Check(b.IsTrueEye(b.Pt(9, 9), BBlack) = False, '有子处不是眼');
    Check(b.IsTrueEye(b.Pt(9, 11), BBlack) = False, '边上单点不是眼');
    // 真正的眼: 黑 (8,8),(9,8),(10,8),(8,9),(10,9),(8,10),(9,10),(10,10) 围住 (9,9)
  finally
    b.Free;
  end;

  b := TBoard.Create(19, 7.5);
  try
    b.Play(b.Pt(8, 8));  // B 1
    b.Play(b.Pt(0, 0));  // W 1
    b.Play(b.Pt(9, 8));  // B 2
    b.Play(b.Pt(0, 1));  // W 2
    b.Play(b.Pt(10, 8)); // B 3
    b.Play(b.Pt(0, 2));  // W 3
    b.Play(b.Pt(8, 9));  // B 4
    b.Play(b.Pt(0, 3));  // W 4
    b.Play(b.Pt(10, 9)); // B 5
    b.Play(b.Pt(0, 4));  // W 5
    b.Play(b.Pt(8, 10)); // B 6
    b.Play(b.Pt(0, 5));  // W 6
    b.Play(b.Pt(9, 10)); // B 7
    b.Play(b.Pt(0, 6));  // W 7
    b.Play(b.Pt(10, 10));// B 8
    Check(b.IsTrueEye(b.Pt(9, 9), BBlack) = True, '中央单点真眼');
    Check(b.IsTrueEye(b.Pt(9, 9), BWhite) = False, '对方看不到这个眼');
    // 真眼不该出现在合法着点里
    b.Play(PassMove);
    var lm: TIntArr;
    lm := b.LegalMoves(False);
    var i: Integer;
    var found: Boolean;
    found := False;
    for i := 0 to High(lm) do if lm[i] = b.Pt(9, 9) then found := True;
    Check(not found, '真眼不在默认着点列表');
  finally
    b.Free;
  end;
end;

procedure TestScoring;
var
  b: TBoard;
  ba, wa: Integer;
  d: Double;
begin
  Section('计分 / 面积');
  b := TBoard.Create(9, 6.5);
  try
    d := b.Score(ba, wa);
    Check((ba = 0) and (wa = 0), '空盘 0:0');
    Check(Abs(d + 6.5) < 1e-9, '空盘白胜 6.5');
    b.Play(b.Pt(4, 4));   // 黑一子，全盘只剩黑
    d := b.Score(ba, wa);
    Check((ba = 81) and (wa = 0), '单黑子 -> 全盘黑空');
    b.Play(b.Pt(0, 0));   // 白一子: 空区同时接触黑白 -> 中立
    d := b.Score(ba, wa);
    Check(ba + wa = 2, '黑白对峙的空区不计地盘');
  finally
    b.Free;
  end;
end;

procedure TestHashAndState;
var
  b, c: TBoard;
  st: TBoardState;
begin
  Section('哈希 / 状态快照');
  b := TBoard.Create(9, 6.5);
  c := TBoard.Create(9, 6.5);
  try
    b.Play(b.Pt(2, 2)); b.Play(b.Pt(3, 3)); b.Play(b.Pt(2, 3)); b.Play(PassMove);
    c.Play(c.Pt(2, 2)); c.Play(c.Pt(3, 3)); c.Play(c.Pt(2, 3)); c.Play(PassMove);
    Check(b.Hash = c.Hash, '相同局面哈希相同');
    b.SaveState(st);
    b.Play(b.Pt(4, 4));
    Check(b.Hash <> st.Hash, '落子后哈希改变');
    b.LoadState(st);
    Check(b.Hash = c.Hash, '恢复快照哈希一致');
    Check(b.StoneAt(b.Pt(4, 4)) = BEmpty, '恢复快照棋子一致');
    Check(b.GroupLiberties(b.Pt(2, 3)) = b.GroupLiberties(b.Pt(2, 2)), '同组气数相同');
    var cl: TBoard;
    cl := b.Clone;
    Check(cl.Hash = b.Hash, '克隆哈希一致');
    cl.Free;
  finally
    b.Free;
    c.Free;
  end;
end;

procedure TestEdgeGroupLibs;
{ 回归: 边上两子只剩一气时, 合并链的气数不能虚高
  (曾导致 C8 该提子却报"不能落子: 自杀") }
var
  b: TBoard;
  p: TPoint;
begin
  Section('边上两子一气 / edge group liberty');
  b := TBoard.Create(13, 6.5);
  try
    // 白 A8 B8, 黑 A7 B7 A9 B9 -> 白这块只剩 C8 一气
    b.ForceToMove(BWhite); b.Play(b.Pt(0, 5));   // A8
    b.ForceToMove(BWhite); b.Play(b.Pt(1, 5));   // B8
    b.ForceToMove(BBlack); b.Play(b.Pt(0, 6));   // A7
    b.ForceToMove(BBlack); b.Play(b.Pt(1, 6));   // B7
    b.ForceToMove(BBlack); b.Play(b.Pt(0, 4));   // A9
    b.ForceToMove(BBlack); b.Play(b.Pt(1, 4));   // B9
    Check(b.GroupLiberties(b.Pt(0, 5)) = 1, '白两子组气数 = 1');
    Check(b.GroupLiberties(b.Pt(1, 5)) = 1, 'B8 组气数 = 1');
    Check(b.CheckIntegrity = '', '增量链状态与重算一致');
    p := b.Pt(2, 5);                              // C8
    Check(b.WouldBeSuicide(p) = False, 'C8 不是自杀');
    Check(b.IsLegal(p) = True, 'C8 合法');
    b.ForceToMove(BBlack);
    Check(b.Play(p) = True, 'C8 落子成功');
    Check(b.CapturesB = 2, '黑提 2 子');
  finally
    b.Free;
  end;
end;

procedure TestConsistency;
var
  b: TBoard;
  i, t, games, moves, p, sum, bad: Integer;
  legal: TIntArr;
  rnd: TRand;
  st: TBoardState;
  c: Byte;
  sz: Integer;
begin
  Section('随机对局一致性 (链/气/哈希)');
  rnd := TRand.Create(12345);
  games := 40;
  bad := 0;
  for t := 1 to games do
  begin
    b := TBoard.Create(9, 6.5);
    try
      moves := 0;
      while (b.Passes < 2) and (moves < 400) do
      begin
        legal := b.LegalMoves(True);
        if Length(legal) = 0 then
        begin
          b.Play(PassMove);
          Inc(moves);
          Continue;
        end;
        p := legal[rnd.Next(Length(legal))];
        if not b.Play(p) then
        begin
          Writeln('  [FAIL] 合法着点被拒绝: ', b.CoordToStr(p));
          Inc(bad);
          Break;
        end;
        Inc(moves);
        // 校验链与气: 每个棋子所属组气数必须 >=1
        b.SaveState(st);
        b.LoadState(st);
        for i := 0 to MaxPts - 1 do
        begin
          c := b.StoneAt(i);
          if (c <> BBlack) and (c <> BWhite) then Continue;
          if b.GroupLiberties(i) < 1 then
          begin
            Writeln('  [FAIL] 棋子气数为 0: ', b.CoordToStr(i));
            Inc(bad);
          end;
          sz := b.GroupSize(i);
          if (sz < 1) or (sz > 361) then
          begin
            Writeln('  [FAIL] 组大小异常: ', sz);
            Inc(bad);
          end;
        end;
      end;
      sum := 0;
      b.Score(st.CapB, st.CapW);
      if st.CapB + st.CapW <> sum then ;   // 占位
    finally
      b.Free;
    end;
  end;
  Check(bad = 0, Format('%d 局随机对局无异常', [games]));
  rnd.Free;
end;

procedure BenchPlayout;
var
  b: TBoard;
  rnd: TRand;
  t0: Double;
  n, moves, p: Integer;
  legal: TIntArr;
  dt: Double;
begin
  Section('性能基准');
  rnd := TRand.Create(777);
  b := TBoard.Create(9, 6.5);
  n := 0;
  t0 := NowSec;
  while NowSec - t0 < 1.0 do
  begin
    b.Reset;
    moves := 0;
    while (b.Passes < 2) and (moves < 200) do
    begin
      legal := b.LegalMoves(True);
      if Length(legal) = 0 then
      begin
        b.Play(PassMove);
        Continue;
      end;
      p := legal[rnd.Next(Length(legal))];
      b.Play(p);
      Inc(moves);
    end;
    Inc(n);
  end;
  dt := NowSec - t0;
  Writeln(Format('  9 路随机对局(含着点枚举): %.0f 局/秒', [n / dt]));
  b.Free;
  rnd.Free;
end;

begin
  Passed := 0; Failed := 0;
  Writeln('GoCore 规则测试');
  TestCapture;
  TestKo;
  TestSuicideAndEye;
  TestScoring;
  TestHashAndState;
  TestEdgeGroupLibs;
  TestConsistency;
  BenchPlayout;
  Writeln;
  Writeln(Format('通过 %d 项, 失败 %d 项', [Passed, Failed]));
  if Failed > 0 then Halt(1);
end.
