unit GoZero;
{ AlphaGo Zero 风格: PUCT 搜索 + 自对弈 + 训练管线
  - 搜索不做随机模拟, 叶子节点直接用网络评估 (策略先验 + 价值)
  - 自对弈记录 (局面特征, MCTS 访问分布, 终局胜负) 作为训练样本
  - 训练: 交叉熵(策略) + 均方误差(价值), Adam 优化 }

interface

uses
  SysUtils, Classes, Math, GoCore, GoUtil, GoNet;

const
  ZeroMaxDepth = 512;

type
  TZeroNode = record
    Move: Integer;
    Parent, FirstChild, NextSibling: Integer;
    N: Integer;
    W: Double;
    P: Double;
    Expanded: Boolean;
  end;

  TSelfPlaySample = record
    Feat: array of Byte;         // NumFeat*N*N
    Pi: TSingleArr;              // N*N+1
    Z: Single;                   // 终局结果 (行棋方视角)
    ToMove: Byte;
  end;

  TSampleBuffer = class
  private
    FItems: array of TSelfPlaySample;
    FCount: Integer;
    FCapacity: Integer;
  public
    procedure Add(const s: TSelfPlaySample);
    procedure Clear;
    procedure Shuffle(rnd: TRand);
    function  GetItem(i: Integer): TSelfPlaySample;
    procedure SetZ(i: Integer; v: Single);
    property Count: Integer read FCount;
    property Items[i: Integer]: TSelfPlaySample read GetItem;
  end;

  { PUCT 搜索 }
  TZeroSearch = class
  private
    FBoard: TBoard;
    FNet: TGoNet;
    FNodes: array of TZeroNode;
    FNodeCount: Integer;
    FRoot: Integer;
    FPath: array[0..ZeroMaxDepth - 1] of Integer;
    FPathLen: Integer;
    FC: Double;
    FNoise: Double;
    FRand: TRand;
    FRootState: TBoardState;
    FFeatCache: TSingleArr;
    FPolValid: Boolean;
    FAllowPass: Boolean;
    function  NewNode(move, parent: Integer; prior: Double): Integer;
    function  SelectChild(idx: Integer): Integer;
    procedure Expand(idx: Integer);
    function  TerminalValue: Double;
    procedure Backup(idx: Integer; value: Double);
  public
    constructor Create(ABoard: TBoard; ANet: TGoNet);
    destructor Destroy; override;
    procedure ResetTree;
    procedure Run(nSims: Integer);
    function  BestMove: Integer;
    function  VisitDistribution(temp: Double): TSingleArr;
    function  RootValue: Double;
    function  RootN: Integer;
    property RootVisits: Integer read RootN;
    property CPuct: Double read FC write FC;
    property AllowPass: Boolean read FAllowPass write FAllowPass;
    property DirichletNoise: Double read FNoise write FNoise;
  end;

  TTrainStats = record
    LossPol, LossVal, LossTotal: Double;
    Batches: Integer;
  end;

function AreaScore(b: TBoard): Double;                 // 黑 - 白 (含贴目)
procedure SelfPlayGame(net: TGoNet; buf: TSampleBuffer; const cfg: TNetConfig;
  komi: Double; nSims: Integer; maxMoves: Integer; rnd: TRand; out nMoves: Integer;
  out resultText: string);
function TrainOnBuffer(net: TGoNet; buf: TSampleBuffer; epochs, batchSize: Integer;
  lr: Double; rnd: TRand): TTrainStats;
function EvalMatch(netA, netB: TGoNet; const cfg: TNetConfig; komi: Double;
  nGames, nSims: Integer; rnd: TRand): Double;          // A 的胜率

implementation

function TerminalScore(b: TBoard): Double;
begin
  Result := b.AreaDiff - b.Komi;
end;

{ 用面积法算终局分 (不含死活判定, 快速对局用) }
function AreaScore(b: TBoard): Double;
begin
  Result := b.AreaDiff - b.Komi;
end;

{ ---------------- TSampleBuffer ---------------- }

procedure TSampleBuffer.Add(const s: TSelfPlaySample);
begin
  if FCount >= FCapacity then
  begin
    if FCapacity = 0 then FCapacity := 1024;
    FCapacity := FCapacity * 2;
    SetLength(FItems, FCapacity);
  end;
  FItems[FCount] := s;
  FItems[FCount].Pi := Copy(s.Pi);
  FItems[FCount].Feat := Copy(s.Feat);
  Inc(FCount);
end;

procedure TSampleBuffer.Clear;
begin
  FCount := 0;
  SetLength(FItems, 0);
  FCapacity := 0;
end;

function TSampleBuffer.GetItem(i: Integer): TSelfPlaySample;
begin
  Result := FItems[i];
end;

procedure TSampleBuffer.SetZ(i: Integer; v: Single);
begin
  FItems[i].Z := v;
end;

procedure TSampleBuffer.Shuffle(rnd: TRand);
var
  i, j: Integer;
  t: TSelfPlaySample;
begin
  for i := FCount - 1 downto 1 do
  begin
    j := rnd.Next(i + 1);
    if i <> j then
    begin
      t := FItems[i];
      FItems[i] := FItems[j];
      FItems[j] := t;
    end;
  end;
end;

{ ---------------- TZeroSearch ---------------- }

constructor TZeroSearch.Create(ABoard: TBoard; ANet: TGoNet);
begin
  FBoard := ABoard;
  FNet := ANet;
  FPolValid := False;
  FRand := TRand.Create(Random(MaxInt));
  FC := 2.5;
  FNoise := 0.25;
  FAllowPass := True;
  ResetTree;
end;

destructor TZeroSearch.Destroy;
begin
  FRand.Free;
  inherited;
end;

procedure TZeroSearch.ResetTree;
begin
  FPolValid := False;
  FNodeCount := 0;
  FBoard.SaveState(FRootState);
  FRoot := NewNode(NullMove, -1, 1.0);
  Expand(FRoot);
  FRootState := FBoard.Snapshot;
end;

function TZeroSearch.NewNode(move, parent: Integer; prior: Double): Integer;
begin
  if FNodeCount >= Length(FNodes) then
    SetLength(FNodes, FNodeCount + 1024);
  FNodes[FNodeCount].Move := move;
  FNodes[FNodeCount].Parent := parent;
  FNodes[FNodeCount].FirstChild := -1;
  FNodes[FNodeCount].NextSibling := -1;
  FNodes[FNodeCount].N := 0;
  FNodes[FNodeCount].W := 0;
  FNodes[FNodeCount].P := prior;
  FNodes[FNodeCount].Expanded := False;
  Result := FNodeCount;
  Inc(FNodeCount);
end;

function TZeroSearch.TerminalValue: Double;
var
  d: Double;
begin
  // 终局: 用面积法判定胜负, 返回行棋方视角的 +1/-1
  d := AreaScore(FBoard);
  if FBoard.ToMove = BBlack then
  begin
    if d > 0 then Result := 1 else if d < 0 then Result := -1 else Result := 0;
  end
  else
  begin
    if d < 0 then Result := 1 else if d > 0 then Result := -1 else Result := 0;
  end;
end;

procedure TZeroSearch.Expand(idx: Integer);
var
  feat, pol: TSingleArr;
  lm: TIntArr;
  i, m, child, last: Integer;
  sum, pr: Double;
  n: Integer;
begin
  FNodes[idx].Expanded := True;
  n := FNet.Config.Size * FNet.Config.Size;
  if FBoard.GameOver then Exit;
  if not FPolValid then
  begin
    FNet.ExtractFeatures(FBoard, FFeatCache);
    FNet.Forward(FFeatCache);
  end;
  FPolValid := False;
  lm := FBoard.LegalMoves(False);
  sum := 0;
  last := -1;
  for i := 0 to High(lm) do
  begin
    m := lm[i];
    pr := FNet.PolicyAt(PointToPolicy(m, FNet.Config.Size));
    sum := sum + pr;
    child := NewNode(m, idx, pr);
    if last < 0 then FNodes[idx].FirstChild := child
    else FNodes[last].NextSibling := child;
    last := child;
  end;
  // 停一手: 允许时作为候选; 若没有别的合法着法也必须有
  if FAllowPass or (last < 0) then
  begin
    child := NewNode(PassMove, idx, FNet.PolicyAt(n));
    sum := sum + FNet.PolicyAt(n);
    if last < 0 then FNodes[idx].FirstChild := child
    else FNodes[last].NextSibling := child;
  end;
  // 归一化先验
  if sum > 1E-6 then
  begin
    child := FNodes[idx].FirstChild;
    while child >= 0 do
    begin
      FNodes[child].P := FNodes[child].P / sum;
      child := FNodes[child].NextSibling;
    end;
  end
  else
  begin
    i := 0;
    child := FNodes[idx].FirstChild;
    while child >= 0 do begin Inc(i); child := FNodes[child].NextSibling; end;
    child := FNodes[idx].FirstChild;
    while child >= 0 do
    begin
      FNodes[child].P := 1.0 / (i + 1);
      child := FNodes[child].NextSibling;
    end;
  end;
end;

function TZeroSearch.SelectChild(idx: Integer): Integer;
var
  c, best: Integer;
  bestScore, q, u, sq: Double;
begin
  best := -1;
  bestScore := -1E30;
  sq := Sqrt(Max(1, FNodes[idx].N));
  c := FNodes[idx].FirstChild;
  while c >= 0 do
  begin
    if FNodes[c].N = 0 then
      q := 0
    else
      q := FNodes[c].W / FNodes[c].N;
    u := FC * FNodes[c].P * sq / (1 + FNodes[c].N);
    if q + u > bestScore then
    begin
      bestScore := q + u;
      best := c;
    end;
    c := FNodes[c].NextSibling;
  end;
  Result := best;
end;

procedure TZeroSearch.Backup(idx: Integer; value: Double);
begin
  while idx >= 0 do
  begin
    Inc(FNodes[idx].N);
    FNodes[idx].W := FNodes[idx].W + value;
    value := -value;
    idx := FNodes[idx].Parent;
  end;
end;

procedure TZeroSearch.Run(nSims: Integer);
var
  sim, cur, next, mv: Integer;
  v: Double;
  terminal: Boolean;
begin
  for sim := 1 to nSims do
  begin
    FBoard.LoadState(FRootState);
    cur := FRoot;
    terminal := False;
    while FNodes[cur].Expanded do
    begin
      next := SelectChild(cur);
      if next < 0 then Break;
      mv := FNodes[next].Move;
      if not FBoard.PlayFast(mv) then
      begin
        // 非法着法(理论上不会发生): 直接停一手
        FBoard.PlayFast(PassMove);
      end;
      cur := next;
      if FBoard.GameOver then
      begin
        terminal := True;
        Break;
      end;
    end;
    if terminal or FBoard.GameOver then
      v := TerminalValue
    else
    begin
      FNet.ExtractFeatures(FBoard, FFeatCache);
      FPolValid := True;
      v := FNet.Forward(FFeatCache);
      if not FNodes[cur].Expanded then Expand(cur);
    end;
    Backup(cur, v);
  end;
  FBoard.LoadState(FRootState);
end;

function TZeroSearch.BestMove: Integer;
var
  c, best: Integer;
begin
  best := -1;
  Result := PassMove;
  c := FNodes[FRoot].FirstChild;
  while c >= 0 do
  begin
    if FNodes[c].N > best then
    begin
      best := FNodes[c].N;
      Result := FNodes[c].Move;
    end;
    c := FNodes[c].NextSibling;
  end;
end;

function TZeroSearch.VisitDistribution(temp: Double): TSingleArr;
var
  c, i: Integer;
  sum, mx: Double;
  n: Integer;
begin
  n := FNet.Config.Size * FNet.Config.Size;
  SetLength(Result, n + 1);
  for i := 0 to High(Result) do Result[i] := 0;
  sum := 0;
  c := FNodes[FRoot].FirstChild;
  while c >= 0 do
  begin
    i := PointToPolicy(FNodes[c].Move, FNet.Config.Size);
    if FNodes[c].N > 0 then
    begin
      if temp <= 1E-3 then
        Result[i] := FNodes[c].N
      else
        Result[i] := Power(FNodes[c].N, 1 / temp);
      sum := sum + Result[i];
    end;
    c := FNodes[c].NextSibling;
  end;
  if sum > 0 then
    for i := 0 to High(Result) do Result[i] := Result[i] / sum;
end;

function TZeroSearch.RootN: Integer;
begin
  Result := FNodes[FRoot].N;
end;

function TZeroSearch.RootValue: Double;
begin
  if FNodes[FRoot].N > 0 then Result := FNodes[FRoot].W / FNodes[FRoot].N
  else Result := 0;
end;

{ ---------------- 自对弈 ---------------- }

procedure SelfPlayGame(net: TGoNet; buf: TSampleBuffer; const cfg: TNetConfig;
  komi: Double; nSims: Integer; maxMoves: Integer; rnd: TRand; out nMoves: Integer;
  out resultText: string);
var
  b: TBoard;
  s: TZeroSearch;
  smp: TSelfPlaySample;
  dist: TSingleArr;
  mv, i, n: Integer;
  temp: Double;
  blackScore: Double;
  z: Single;
  feat: TSingleArr;
  r: Double;
  acc: Double;
begin
  n := cfg.Size;
  b := TBoard.Create(n, komi);
  s := TZeroSearch.Create(b, net);
  try
    nMoves := 0;
    while (not b.GameOver) and (nMoves < maxMoves) do
    begin
      s.AllowPass := False;   // 自对弈不允许主动停一手, 只能在下不动时停
      s.ResetTree;
      s.Run(nSims);
      if nMoves < 16 then temp := 1.0 else temp := 0.0;
      dist := s.VisitDistribution(temp);
      net.ExtractFeatures(b, feat);
      SetLength(smp.Feat, Length(feat));
      for i := 0 to High(feat) do smp.Feat[i] := Round(feat[i] * 255);
      smp.Pi := dist;
      smp.Z := 0;
      smp.ToMove := b.ToMove;
      buf.Add(smp);
      if temp > 0 then
      begin
        // 按访问分布采样
        r := rnd.NextDouble;
        acc := 0;
        mv := PassMove;
        for i := 0 to High(dist) do
        begin
          acc := acc + dist[i];
          if (r <= acc) and (dist[i] > 0) then
          begin
            mv := PolicyToPoint(i, n);
            Break;
          end;
        end;
        if mv = NullMove then mv := s.BestMove;
      end
      else
        mv := s.BestMove;
      if not b.Play(mv) then b.Play(PassMove);
      Inc(nMoves);
    end;
    blackScore := AreaScore(b);
    for i := buf.Count - nMoves to buf.Count - 1 do
    begin
      if buf.FItems[i].ToMove = BBlack then
      begin
        if blackScore > 0 then z := 1 else if blackScore < 0 then z := -1 else z := 0;
      end
      else
      begin
        if blackScore < 0 then z := 1 else if blackScore > 0 then z := -1 else z := 0;
      end;
      buf.FItems[i].Z := z;
    end;
    if blackScore > 0 then resultText := Format('B+%.1f', [blackScore])
    else if blackScore < 0 then resultText := Format('W+%.1f', [-blackScore])
    else resultText := 'Jigo';
  finally
    s.Free;
    b.Free;
  end;
end;

{ ---------------- 训练 ---------------- }

function TrainOnBuffer(net: TGoNet; buf: TSampleBuffer; epochs, batchSize: Integer;
  lr: Double; rnd: TRand): TTrainStats;
var
  ep, i, j, bs, n, cnt: Integer;
  feat: TSingleArr;
  pi: TSingleArr;
  v: Double;
  lp, lv, l: Double;
begin
  Result.LossPol := 0; Result.LossVal := 0; Result.LossTotal := 0; Result.Batches := 0;
  n := net.Config.Size;
  SetLength(feat, NumFeat * n * n);
  SetLength(pi, n * n + 1);
  for ep := 1 to epochs do
  begin
    buf.Shuffle(rnd);
    i := 0;
    while i < buf.Count do
    begin
      bs := Min(batchSize, buf.Count - i);
      net.ZeroGrad;
      lp := 0; lv := 0;
      for j := 0 to bs - 1 do
      begin
        for cnt := 0 to High(buf.FItems[i + j].Feat) do
          feat[cnt] := buf.FItems[i + j].Feat[cnt] / 255;
        pi := Copy(buf.FItems[i + j].Pi);
        net.Forward(feat);
        v := net.LastValue;
        for cnt := 0 to High(pi) do
          if pi[cnt] > 0 then lp := lp - pi[cnt] * Ln(Max(1E-9, net.PolicyAt(cnt)));
        lv := lv + 0.5 * (v - buf.FItems[i + j].Z) * (v - buf.FItems[i + j].Z);
        net.Backward(pi, buf.FItems[i + j].Z);
      end;
      net.ApplyAdam(lr, bs);
      Result.LossPol := Result.LossPol + lp / bs;
      Result.LossVal := Result.LossVal + lv / bs;
      Inc(Result.Batches);
      Inc(i, bs);
    end;
  end;
  if Result.Batches > 0 then
  begin
    Result.LossPol := Result.LossPol / Result.Batches;
    Result.LossVal := Result.LossVal / Result.Batches;
    Result.LossTotal := Result.LossPol + Result.LossVal;
  end;
end;

{ ---------------- 评估对局 ---------------- }

function EvalMatch(netA, netB: TGoNet; const cfg: TNetConfig; komi: Double;
  nGames, nSims: Integer; rnd: TRand): Double;
var
  g, n, i, mv: Integer;
  b: TBoard;
  s: TZeroSearch;
  cur: TGoNet;
  blackIsA, aWins: Boolean;
  score: Double;
  wins: Double;
begin
  n := cfg.Size;
  wins := 0;
  for g := 1 to nGames do
  begin
    b := TBoard.Create(n, komi);
    blackIsA := (g mod 2) = 1;
    if blackIsA then cur := netA else cur := netB;
    s := TZeroSearch.Create(b, cur);
    try
      i := 0;
      while (not b.GameOver) and (i < 2 * n * n) do
      begin
        if blackIsA then
        begin
          if b.ToMove = BBlack then s.FNet := netA else s.FNet := netB;
        end
        else
        begin
          if b.ToMove = BBlack then s.FNet := netB else s.FNet := netA;
        end;
        s.AllowPass := False;
        s.ResetTree;
        s.Run(nSims);
        mv := s.BestMove;
        if not b.Play(mv) then b.Play(PassMove);
        Inc(i);
      end;
      score := AreaScore(b);
      if blackIsA then aWins := score > 0 else aWins := score < 0;
      if aWins then wins := wins + 1;
    finally
      s.Free;
      b.Free;
    end;
  end;
  Result := wins / Max(1, nGames);
end;

end.
