program GoTrain;
{ MicroGo 训练/自对弈控制台
  用法:
    GoTrain selftest
    GoTrain selfplay -games 5 -sims 100 -size 9 -show
    GoTrain train    -iters 3 -games 30 -sims 100 -epochs 2 -ch 8 -blocks 1 -out w9.bin
    GoTrain eval     -games 20 -sims 100 -out w9.bin }
{$APPTYPE CONSOLE}
uses
  SysUtils, Classes, Math, GoCore, GoUtil, GoNet, GoZero;

var
  Cfg: TNetConfig;
  Net: TGoNet;
  Buf: TSampleBuffer;
  Rnd: TRand;

function Arg(const name, def: string): string;
var
  i: Integer;
begin
  Result := def;
  for i := 1 to ParamCount - 1 do
    if SameText(ParamStr(i), name) then Exit(ParamStr(i + 1));
end;

function ArgInt(const name: string; def: Integer): Integer;
begin
  Result := StrToIntDef(Arg(name, IntToStr(def)), def);
end;

function ArgFloat(const name: string; def: Double): Double;
begin
  Result := StrToFloatDef(Arg(name, FloatToStr(def)), def);
end;

function HasFlag(const name: string): Boolean;
var
  i: Integer;
begin
  for i := 1 to ParamCount do
    if SameText(ParamStr(i), name) then Exit(True);
  Result := False;
end;

procedure SetupConfig;
begin
  Cfg.Size := ArgInt('-size', 9);
  Cfg.Ch := ArgInt('-ch', 8);
  Cfg.Blocks := ArgInt('-blocks', 1);
  Cfg.ValueHidden := ArgInt('-vh', 64);
end;

procedure PrintBoard(const title: string; b: TBoard);
begin
  Writeln(title);
  Writeln(b.BoardString);
end;

procedure DoSelfTest;
var
  b: TBoard;
  s: TZeroSearch;
  net2: TGoNet;
  st: TTrainStats;
  i, mv: Integer;
  res: string;
begin
  Cfg.Size := 9; Cfg.Ch := 8; Cfg.Blocks := 1; Cfg.ValueHidden := 32;
  Net := TGoNet.Create(Cfg);
  Net.RandomInit(Rnd);
  Writeln(Format('网络: %d 路, %d 通道, %d 残差块, 权重 %d 个',
    [Cfg.Size, Cfg.Ch, Cfg.Blocks, Net.NumWeights]));
  b := TBoard.Create(9, 6.5);
  s := TZeroSearch.Create(b, Net);
  try
    s.ResetTree;
    s.Run(200);
    Writeln('搜索 200 次模拟完成, 最佳着法: ', b.CoordToStr(s.BestMove));
    Writeln(Format('根节点访问数 %d, 价值 %.3f', [s.RootN, s.RootValue]));
    for i := 1 to 20 do
    begin
      mv := s.BestMove;
      if not b.Play(mv) then b.Play(PassMove);
      s.ResetTree;
      s.Run(100);
      if b.GameOver then Break;
    end;
    PrintBoard('自对弈 20 手后的局面:', b);
  finally
    s.Free;
    b.Free;
  end;
  // 训练几步, 确认损失下降
  Buf := TSampleBuffer.Create;
  Writeln('生成 2 局自对弈样本...');
  for i := 1 to 2 do
  begin
    SelfPlayGame(Net, Buf, Cfg, 6.5, 60, 200, Rnd, mv, res);
    Writeln(Format('  第 %d 局 %s, %d 手', [i, res, mv]));
  end;
  Writeln('样本数: ', Buf.Count);
  st := TrainOnBuffer(Net, Buf, 2, 32, 0.01, Rnd);
  Writeln(Format('训练: 策略损失 %.4f, 价值损失 %.4f, 批次数 %d',
    [st.LossPol, st.LossVal, st.Batches]));
  Net.SaveToFile('selftest.bin');
  net2 := TGoNet.Create(Cfg);
  net2.LoadFromFile('selftest.bin');
  Writeln('权重保存/读取成功');
  net2.Free;
end;

procedure DoTrain;
var
  it, g, mv, games, sims, epochs, batch: Integer;
  lr, komi: Double;
  res: string;
  st: TTrainStats;
  t0: Double;
  outFile: string;
  totalMoves: Integer;
begin
  SetupConfig;
  games := ArgInt('-games', 20);
  sims := ArgInt('-sims', 100);
  epochs := ArgInt('-epochs', 2);
  batch := ArgInt('-batch', 32);
  lr := ArgFloat('-lr', 0.01);
  komi := ArgFloat('-komi', 6.5);
  outFile := Arg('-out', Format('weights%d.bin', [Cfg.Size]));
  Net := TGoNet.Create(Cfg);
  if FileExists(outFile) then
  begin
    Net.LoadFromFile(outFile);
    Writeln('载入已有权重: ', outFile);
  end
  else
  begin
    Net.RandomInit(Rnd);
    Writeln('随机初始化新网络');
  end;
  Writeln(Format('配置: %d 路, %d 通道, %d 残差块, %d 次模拟/手',
    [Cfg.Size, Cfg.Ch, Cfg.Blocks, sims]));
  Buf := TSampleBuffer.Create;
  for it := 1 to ArgInt('-iters', 1) do
  begin
    Buf.Clear;
    t0 := NowSec;
    totalMoves := 0;
    for g := 1 to games do
    begin
      SelfPlayGame(Net, Buf, Cfg, komi, sims, Cfg.Size * Cfg.Size * 2, Rnd, mv, res);
      totalMoves := totalMoves + mv;
      Write(Format('  第 %d 局 %s (%d 手) ', [g, res, mv]));
      if (g mod 4) = 0 then Writeln;
    end;
    Writeln;
    Writeln(Format('  自对弈 %d 局 %d 手, 用时 %.1f 秒, 样本 %d 条',
      [games, totalMoves, NowSec - t0, Buf.Count]));
    t0 := NowSec;
    st := TrainOnBuffer(Net, Buf, epochs, batch, lr, Rnd);
    Writeln(Format('  训练 %d 个批次, 用时 %.1f 秒, 策略损失 %.4f, 价值损失 %.4f',
      [st.Batches, NowSec - t0, st.LossPol, st.LossVal]));
    Net.SaveToFile(outFile);
    Writeln('  已保存: ', outFile);
  end;
end;

procedure DoSelfPlay;
var
  g, mv, sims, games: Integer;
  res: string;
  outFile: string;
begin
  SetupConfig;
  games := ArgInt('-games', 3);
  sims := ArgInt('-sims', 100);
  outFile := Arg('-out', Format('weights%d.bin', [Cfg.Size]));
  Net := TGoNet.Create(Cfg);
  if FileExists(outFile) then Net.LoadFromFile(outFile) else Net.RandomInit(Rnd);
  Buf := TSampleBuffer.Create;
  for g := 1 to games do
  begin
    SelfPlayGame(Net, Buf, Cfg, 6.5, sims, Cfg.Size * Cfg.Size * 2, Rnd, mv, res);
    Writeln(Format('第 %d 局: %s, %d 手', [g, res, mv]));
  end;
end;

procedure DoEval;
var
  a, b2: TGoNet;
  wr: Double;
  outFile: string;
begin
  SetupConfig;
  outFile := Arg('-out', Format('weights%d.bin', [Cfg.Size]));
  Net := TGoNet.Create(Cfg);
  if FileExists(outFile) then Net.LoadFromFile(outFile) else Net.RandomInit(Rnd);
  b2 := TGoNet.Create(Cfg);
  b2.RandomInit(Rnd);
  Writeln('网络 vs 随机初始化网络 (每次 100 次模拟):');
  wr := EvalMatch(Net, b2, Cfg, 6.5, ArgInt('-games', 10), 100, Rnd);
  Writeln(Format('  胜率 %.0f%%', [wr * 100]));
  b2.Free;
end;

begin
  Rnd := TRand.Create(Random(MaxInt));
  Buf := nil;
  try
    if ParamStr(1) = 'selftest' then DoSelfTest
    else if ParamStr(1) = 'selfplay' then DoSelfPlay
    else if ParamStr(1) = 'eval' then DoEval
    else DoTrain;
  finally
    Buf.Free;
    Net.Free;
  end;
end.
