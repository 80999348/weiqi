unit GoEngine;
{ ==============================================================================
  GoEngine - MCTS + RAVE 围棋搜索引擎 (Pachi / michi 风格)
  ------------------------------------------------------------------------------
  算法要点:
    * UCT 树搜索 + RAVE(AMAF) 混合估值:
        beta  = av / (av + v + v*av/RAVE_EQUIV)
        value = beta*rave + (1-beta)*(w+pw)/(v+pv)
    * 展开先验: 吃子 / 3x3 模式 / 共同命运图(CFG)距离 / 一二线惩罚 / 自紧气惩罚
    * 蒙特卡洛模拟: 局部吃子启发 + 模式启发 + 随机着法, 自紧气概率拒绝
    * 面积计分(Tromp-Taylor), 时间控制, 认输阈值, 形势图估计
  ============================================================================== }

{$IFDEF FPC}{$MODE DELPHI}{$ENDIF}
{$R-}{$Q-}{$H+}

interface

uses
  SysUtils, Math, Classes, GoCore, GoUtil;

const
  NodeChunk = 8192;
  MaxDepth  = 256;

type
  TEngineConfig = record
    Sims: Integer;              // 模拟次数上限
    TimeLimitMs: Double;        // 时间上限 (0 = 不限)
    RaveEquiv: Double;          // RAVE 等价系数
    ExploreC: Double;           // UCT 探索系数 (0 = 纯贪心, 同 michi)
    CenterValue: Boolean;       // 价值按基线居中(消偏置) vs 直接判胜负
    ExpandVisits: Integer;      // 展开阈值
    MaxPlayout: Integer;        // 单次模拟最大步数
    ResignWinRate: Double;      // 低于此胜率认输
    CaptureProb: Double;        // 模拟中采用吃子启发概率
    PatternProb: Double;        // 模拟中采用模式启发概率
    SelfAtariReject: Double;    // 模拟中拒绝自紧气概率
    Seed: Integer;
  end;

  TMoveInfo = record
    Move: Integer;
    Visits: Integer;
    WinRate: Double;
    Prior: Double;
  end;
  TMoveInfoArr = array of TMoveInfo;

  TNode = record
    Move: Integer;
    Parent, FirstChild, NextSibling: Integer;
    Visits: Integer;
    Wins: Double;               // 累计局面质量 0..1 (按目差平滑, 不是 0/1 胜负)
    PriorV, PriorW: Single;
    AVisits, AWins: Integer;
    Expanded: Boolean;
    ToMove: Byte;
  end;

  TMctsEngine = class
  private
    FBoard: TBoard;
    FNodes: array of TNode;
    FNodeCount: Integer;
    FRoot: Integer;
    FRand: TRand;
    FPath: array[0..MaxDepth - 1] of Integer;
    FSnaps: array[0..MaxDepth - 1] of TBoardState;
    FPathLen: Integer;
    FAMAF: array[0..MaxPts - 1] of ShortInt;
    FOwner: array[0..MaxPts - 1] of Double;
    FConfig: TEngineConfig;
    FRootState: TBoardState;
    FSims: Integer;
    FWinRate: Double;
    FBestMove: Integer;
    FTimeUp: Boolean;
    FDeadline: Double;
    FScoreForUpdate: Integer;
  FValueForUpdate: Double;      // 本轮模拟的局面质量 (0..1)
  FAvgM: Double;                // 目差基线 (随机模拟的系统偏置, 用于居中)
  FRootMarginSum: Double;       // 根视角绝对目差累计 (仅用于显示胜率)
  FRootMarginN: Integer;
  public
    FTimeDescent, FTimeExpand, FTimePlayout, FTimeUpdate: Double;
    DbgMoves, DbgPlays, DbgCanPlay, DbgStep3: Int64;
    function  BenchMoves(n: Integer): Double;
  private
    function  NewNode(move: Integer; parent: Integer; toMove: Byte): Integer;
    procedure Expand(idx: Integer);
    function  SelectChild(idx: Integer): Integer;
    function  Urgency(const n: TNode): Double;
    function  Playout: Integer;
    function  GenPlayoutMove: Integer;
    procedure Update;
    procedure RestorePath(depth: Integer);
    function  ChildWithMove(idx, move: Integer): Integer;
    procedure BuildPattern3(const s: string);
  public
    constructor Create(ABoard: TBoard; const cfg: TEngineConfig);
    destructor Destroy; override;
    function  GenMove: Integer;                       // 搜索并返回最佳着法
    procedure Advance(move: Integer);                 // 走子后树根前移(复用子树)
    procedure ResetTree;
    function  TopMoves(count: Integer): TMoveInfoArr;
    procedure EstimateOwner(iterations: Integer);     // 形势图估计
    function  OwnerAt(p: TPoint): Double;             // -1..1, 正为黑
    function  RootVisits: Integer;
    function  BenchPlayouts(n: Integer): Double;      // 基准: 每秒模拟次数
    property WinRate: Double read FWinRate;
    property Simulations: Integer read FSims;
    property BestMove: Integer read FBestMove;
    property Config: TEngineConfig read FConfig write FConfig;
    property Rand: TRand read FRand;
    property Board: TBoard read FBoard;
  end;

function DefaultConfig: TEngineConfig;

implementation

var
  GPatBits: array[0..(262144 div 8) - 1] of Byte;   // 4^9 位图
  GPatReady: Boolean = False;

function PatEncode(const s: string): Integer;
var
  i, v: Integer;
begin
  Result := 0;
  for i := 1 to 9 do
  begin
    case s[i] of
      'X': v := 1;
      'O': v := 2;
      ' ': v := 3;
    else
      v := 0;
    end;
    Result := Result * 4 + v;
  end;
end;

procedure PatAdd(const s: string);
var
  e: Integer;
begin
  e := PatEncode(s);
  GPatBits[e shr 3] := GPatBits[e shr 3] or (1 shl (e and 7));
end;

function PatTest(const s: string): Boolean;
var
  e: Integer;
begin
  e := PatEncode(s);
  Result := (GPatBits[e shr 3] and (1 shl (e and 7))) <> 0;
end;

procedure PatExpandWild(const s: string; pos: Integer);
var
  ch: Char;
  set1: string;
  j: Integer;
  t: string;
begin
  if pos > 9 then
  begin
    PatAdd(s);
    Exit;
  end;
  ch := s[pos];
  case ch of
    '?': set1 := '.XO ';
    'x': set1 := '.O ';
    'o': set1 := '.X ';
  else
    set1 := ch;
  end;
  for j := 1 to Length(set1) do
  begin
    t := s;
    t[pos] := set1[j];
    PatExpandWild(t, pos + 1);
  end;
end;

procedure PatAddPattern(const src: array of string);
var
  base: array[0..8] of Char;
  i, t, k: Integer;

  function Transform(kk: Integer): string;
  var
    x, y, nx, ny: Integer;
    ch: Char;
  begin
    Result := '';
    for y := 0 to 2 do
      for x := 0 to 2 do
      begin
        case kk and 3 of
          0: begin nx := x; ny := y; end;
          1: begin nx := 2 - y; ny := x; end;
          2: begin nx := 2 - x; ny := 2 - y; end;
        else
          begin nx := y; ny := 2 - x; end;
        end;
        if (kk and 4) <> 0 then nx := 2 - nx;
        ch := base[ny * 3 + nx];
        if (kk and 8) <> 0 then
          case ch of
            'X': ch := 'O';
            'O': ch := 'X';
            'x': ch := 'o';
            'o': ch := 'x';
          end;
        Result := Result + ch;
      end;
  end;

begin
  for i := 0 to 8 do
    base[i] := src[i div 3][(i mod 3) + 1];
  for t := 0 to 15 do
  begin
    k := t;
    PatExpandWild(Transform(k), 1);
  end;
end;

procedure BuildPatterns;
begin
  if GPatReady then Exit;
  FillChar(GPatBits, SizeOf(GPatBits), 0);
  // 取自 michi/Pachi 的 3x3 模拟模式表 (X=己方, O=对方, .=空, ' '=界外)
  PatAddPattern(['XOX', '...', '???']);   // 扳-包
  PatAddPattern(['XO.', '...', '?.?']);   // 不切断的扳
  PatAddPattern(['XO?', 'X..', 'x.?']);   // 曲
  PatAddPattern(['.O.', 'X..', '...']);   // 碰/肩冲
  PatAddPattern(['XO?', 'O.o', '?o?']);   // 未保护的断
  PatAddPattern(['XO?', 'O.X', '???']);   // 被刺的断
  PatAddPattern(['?X?', 'O.O', 'ooo']);   // 出
  PatAddPattern(['OX?', 'o.O', '???']);   // 小飞断
  PatAddPattern(['X.?', 'O.?', '   ']);   // 边上追
  PatAddPattern(['OX?', 'X.O', '   ']);   // 边上挡断
  PatAddPattern(['?X?', 'x.O', '   ']);   // 边上连
  PatAddPattern(['?XO', 'x.x', '   ']);   // 边上立
  PatAddPattern(['?OX', 'X.O', '   ']);   // 边上断
  GPatReady := True;
end;

function DefaultConfig: TEngineConfig;
begin
  Result.Sims := 20000;
  Result.TimeLimitMs := 0;
  Result.RaveEquiv := 3500;
  Result.ExploreC := 0.35;
  Result.CenterValue := True;
  Result.ExpandVisits := 4;
  Result.MaxPlayout := 400;
  Result.ResignWinRate := 0.08;
  Result.CaptureProb := 0.95;
  Result.PatternProb := 0.95;
  Result.SelfAtariReject := 0.95;
  Result.Seed := 12345;
end;

{ TMctsEngine }

constructor TMctsEngine.Create(ABoard: TBoard; const cfg: TEngineConfig);
begin
  inherited Create;
  BuildPatterns;
  FBoard := ABoard;
  FConfig := cfg;
  FRand := TRand.Create(cfg.Seed);
  SetLength(FNodes, NodeChunk);
  FNodeCount := 0;
  FRoot := 0;
  ResetTree;
end;

destructor TMctsEngine.Destroy;
begin
  FRand.Free;
  inherited;
end;

function TMctsEngine.NewNode(move: Integer; parent: Integer; toMove: Byte): Integer;
begin
  if FNodeCount >= Length(FNodes) then
    SetLength(FNodes, FNodeCount + NodeChunk);
  Result := FNodeCount;
  Inc(FNodeCount);
  FNodes[Result].Move := move;
  FNodes[Result].Parent := parent;
  FNodes[Result].FirstChild := 0;
  FNodes[Result].NextSibling := 0;
  FNodes[Result].Visits := 0;
  FNodes[Result].Wins := 0;
  FNodes[Result].PriorV := 10;
  FNodes[Result].PriorW := 5;
  FNodes[Result].AVisits := 0;
  FNodes[Result].AWins := 0;
  FNodes[Result].Expanded := False;
  FNodes[Result].ToMove := toMove;
  if parent > 0 then
  begin
    FNodes[Result].NextSibling := FNodes[parent].FirstChild;
    FNodes[parent].FirstChild := Result;
  end;
end;

procedure TMctsEngine.ResetTree;
begin
  FNodeCount := 1;          // 索引 0 保留为 nil
  FRoot := 0;
  FBoard.SaveState(FRootState);
  FRoot := NewNode(NullMove, 0, FBoard.ToMove);
  FSims := 0;
  FWinRate := 0.5;
  FBestMove := NullMove;
  FPathLen := 0;
end;

function TMctsEngine.ChildWithMove(idx, move: Integer): Integer;
var
  c: Integer;
begin
  c := FNodes[idx].FirstChild;
  while c > 0 do
  begin
    if FNodes[c].Move = move then Exit(c);
    c := FNodes[c].NextSibling;
  end;
  Result := 0;
end;

procedure TMctsEngine.Advance(move: Integer);
var
  c: Integer;
begin
  c := ChildWithMove(FRoot, move);
  if c > 0 then
  begin
    FNodes[c].Parent := 0;
    FNodes[c].NextSibling := 0;
    FRoot := c;
    FNodes[c].PriorV := 10;
    FNodes[c].PriorW := 5;
    FPathLen := 0;
  end
  else
    ResetTree;
end;

procedure CfgDistances(b: TBoard; from: TPoint; var dist: array of Integer);
var
  fringe: array[0..MaxPts - 1] of Integer;
  head, tail, c, i, d, q: Integer;
  cd: Byte;
begin
  for i := 0 to High(dist) do dist[i] := -1;
  if (from < 0) or (from >= MaxPts) then Exit;
  dist[from] := 0;
  head := 0; tail := 0;
  fringe[tail] := from; Inc(tail);
  while head < tail do
  begin
    c := fringe[head]; Inc(head);
    cd := b.StoneAt(c);
    for i := 0 to 3 do
    begin
      q := b.NeighborOf(c, i);
      if q < 0 then Continue;
      if (dist[q] >= 0) and (dist[q] <= dist[c]) then Continue;
      if (cd <> BEmpty) and (b.StoneAt(q) = cd) then
        d := dist[c]
      else
        d := dist[c] + 1;
      if (dist[q] < 0) or (dist[q] > d) then
      begin
        dist[q] := d;
        if tail < MaxPts then
        begin
          fringe[tail] := q; Inc(tail);
        end;
      end;
    end;
  end;
end;

procedure TMctsEngine.BuildPattern3(const s: string);
begin
end;

procedure TMctsEngine.Expand(idx: Integer);
var
  p, q, i, x, y, mv, cap, h, n, d, sz: Integer;
  c, opp: Byte;
  moves: TIntArr;
  dist: array[0..MaxPts - 1] of Integer;
  child: Integer;
  last: Integer;
  pat: string;
  lineOk: Boolean;
  px, py: Integer;
begin
  c := FBoard.ToMove;
  opp := OtherColor(c);
  last := FBoard.LastMove;
  FNodes[idx].Expanded := True;
  if last >= 0 then
    CfgDistances(FBoard, last, dist)
  else
    for i := 0 to High(dist) do dist[i] := -1;

  moves := FBoard.LegalMoves(False);
  // 打乱展开顺序: 空盘上各点完全对称, 固定顺序会让枚举靠前的点(如 A1)永远占优,
  // 导致第一手总是同一个角落
  for i := High(moves) downto 1 do
  begin
    d := FRand.Next(i + 1);
    if d <> i then
    begin
      p := moves[i]; moves[i] := moves[d]; moves[d] := p;
    end;
  end;
  for i := 0 to High(moves) do
  begin
    p := moves[i];
    child := NewNode(p, idx, opp);
    // 1) 吃子先验
    cap := 0;
    for q := 0 to 3 do
    begin
      n := FBoard.NeighborOf(p, q);
      if n < 0 then Continue;
      if FBoard.StoneAt(n) = opp then
      begin
        sz := FBoard.GroupSize(n);
        if FBoard.GroupLiberties(n) = 1 then Inc(cap, sz);
      end;
    end;
    if cap = 1 then
    begin
      FNodes[child].PriorV := FNodes[child].PriorV + 15;
      FNodes[child].PriorW := FNodes[child].PriorW + 15;
    end
    else if cap > 1 then
    begin
      FNodes[child].PriorV := FNodes[child].PriorV + 30;
      FNodes[child].PriorW := FNodes[child].PriorW + 30;
    end;
    // 2) 3x3 模式先验
    px := FBoard.XOf(p);
    py := FBoard.YOf(p);
    pat := '';
    for y := -1 to 1 do
      for x := -1 to 1 do
      begin
        if (px + x < 0) or (px + x >= FBoard.Size) or
           (py + y < 0) or (py + y >= FBoard.Size) then
          pat := pat + ' '
        else
        begin
          case FBoard.StoneAt(FBoard.Pt(px + x, py + y)) of
            BBlack: if c = BBlack then pat := pat + 'X' else pat := pat + 'O';
            BWhite: if c = BWhite then pat := pat + 'X' else pat := pat + 'O';
          else
            pat := pat + '.';
          end;
        end;
      end;
    if PatTest(pat) then
    begin
      FNodes[child].PriorV := FNodes[child].PriorV + 10;
      FNodes[child].PriorW := FNodes[child].PriorW + 10;
    end;
    // 3) CFG 距离先验
    if (last >= 0) and (dist[p] >= 1) and (dist[p] <= 3) then
    begin
      case dist[p] of
        1: d := 24;
        2: d := 22;
      else
        d := 8;
      end;
      FNodes[child].PriorV := FNodes[child].PriorV + d;
      FNodes[child].PriorW := FNodes[child].PriorW + d;
    end;
    // 4) 一/二线惩罚 (四周空荡时)
    h := Min(Min(px, py), Min(FBoard.Size - 1 - px, FBoard.Size - 1 - py));
    if h <= 2 then
    begin
      lineOk := True;
      for q := 0 to 3 do
      begin
        n := FBoard.NeighborOf(p, q);
        if n < 0 then Continue;
        if FBoard.StoneAt(n) <> BEmpty then lineOk := False;
      end;
      if lineOk then
      begin
        // 一/二线(离边 0,1)只加 V 不加 W -> 负先验; 三线(离边 2)V/W 都加 -> 正先验
        if h <= 1 then
          FNodes[child].PriorV := FNodes[child].PriorV + 10
        else
        begin
          FNodes[child].PriorV := FNodes[child].PriorV + 10;
          FNodes[child].PriorW := FNodes[child].PriorW + 10;
        end;
      end;
    end;
    // 5) 自紧气惩罚
    if FBoard.IsSelfAtari(p) then
      FNodes[child].PriorV := FNodes[child].PriorV + 10;
  end;

  if FNodes[idx].FirstChild = 0 then
    NewNode(PassMove, idx, opp);
end;

function TMctsEngine.Urgency(const n: TNode): Double;
var
  v, exp1, rave, beta: Double;
begin
  v := n.Visits + n.PriorV;
  if v <= 0 then Exit(0.5);
  exp1 := (n.Wins + n.PriorW) / v;
  if n.AVisits = 0 then Exit(exp1);
  rave := n.AWins / n.AVisits;
  beta := n.AVisits / (n.AVisits + v + v * n.AVisits / FConfig.RaveEquiv);
  Result := beta * rave + (1 - beta) * exp1;
end;

function TMctsEngine.SelectChild(idx: Integer): Integer;
var
  c, best, t: Integer;
  u, bu: Double;
  cnt, i, j: Integer;
  arr: array[0..MaxPts - 1] of Integer;
begin
  cnt := 0;
  c := FNodes[idx].FirstChild;
  while c > 0 do
  begin
    arr[cnt] := c; Inc(cnt);
    c := FNodes[c].NextSibling;
  end;
  for i := cnt - 1 downto 1 do
  begin
    j := FRand.Next(i + 1);
    t := arr[i]; arr[i] := arr[j]; arr[j] := t;
  end;
  best := arr[0];
  bu := Urgency(FNodes[best]);
  if FConfig.ExploreC > 0 then
    bu := bu + FConfig.ExploreC * Sqrt(Ln(FNodes[idx].Visits + 1) /
      (FNodes[best].Visits + FNodes[best].PriorV + 1));
  for i := 1 to cnt - 1 do
  begin
    u := Urgency(FNodes[arr[i]]);
    // UCT 探索项: 访问少的子节点加分, 否则纯贪心会让多出来的模拟白费
    if FConfig.ExploreC > 0 then
      u := u + FConfig.ExploreC * Sqrt(Ln(FNodes[idx].Visits + 1) /
        (FNodes[arr[i]].Visits + FNodes[arr[i]].PriorV + 1));
    if u > bu then
    begin
      bu := u; best := arr[i];
    end;
  end;
  Result := best;
end;

function TMctsEngine.GenPlayoutMove: Integer;
var
  i, j, k, p, q, n, start, idx, cnt: Integer;
  local: array[0..15] of Integer;
  nLocal: Integer;
  c, opp: Byte;
  ok: Boolean;
begin
  c := FBoard.ToMove;
  opp := OtherColor(c);
  nLocal := 0;
  if FBoard.LastMove >= 0 then
  begin
    local[nLocal] := FBoard.LastMove; Inc(nLocal);
    for i := 0 to 3 do
    begin
      q := FBoard.NeighborOf(FBoard.LastMove, i);
      if q >= 0 then begin local[nLocal] := q; Inc(nLocal); end;
    end;
  end;
  if nLocal > 10 then nLocal := 10;
  // 1) 打吃/吃子
  if FRand.NextDouble < FConfig.CaptureProb then
    for i := 0 to nLocal - 1 do
    begin
      p := local[i];
      if FBoard.StoneAt(p) = BEmpty then Continue;
      if FBoard.GroupLiberties(p) = 1 then
      begin
        for j := 0 to 3 do
        begin
          q := FBoard.NeighborOf(p, j);
          if q < 0 then Continue;
          if FBoard.StoneAt(q) = BEmpty then
            if FBoard.IsLegal(q) then Exit(q);
        end;
      end;
    end;
  // 2) 局部模式: 邻近有两三颗子且不是自紧气
  if FRand.NextDouble < FConfig.PatternProb then
    for i := 0 to nLocal - 1 do
    begin
      p := local[i];
      if FBoard.StoneAt(p) <> BEmpty then Continue;
      if not FBoard.IsLegal(p) then Continue;
      cnt := 0;
      for j := 0 to 3 do
      begin
        n := FBoard.NeighborOf(p, j);
        if n < 0 then Continue;
        if FBoard.StoneAt(n) <> BEmpty then Inc(cnt);
      end;
      if (cnt >= 2) and (cnt <= 3) and not FBoard.IsSelfAtari(p) then
        Exit(p);
    end;
  // 3) 随机着法: 从随机起点扫描, 用合并检查一次性判定
  Inc(DbgStep3);
  start := FRand.Next(FBoard.PointCount);
  for k := 0 to FBoard.PointCount - 1 do
  begin
    idx := start + k;
    if idx >= FBoard.PointCount then Dec(idx, FBoard.PointCount);
    p := FBoard.PointAt(idx);
    Inc(DbgCanPlay);
    if FRand.NextDouble < FConfig.SelfAtariReject then
    begin
      if FBoard.CanPlay(p, True) then Exit(p);
    end
    else
    begin
      if FBoard.CanPlay(p, False) then Exit(p);
    end;
  end;
  Result := PassMove;
end;

function TMctsEngine.Playout: Integer;
var
  passes, moves: Integer;
  p: Integer;
  s, area: Integer;
  startToMove: Byte;
begin
  startToMove := FBoard.ToMove;
  passes := 0;
  moves := 0;
  while (passes < 2) and (moves < FConfig.MaxPlayout) do
  begin
    Inc(DbgMoves);
    p := GenPlayoutMove;
    if p = PassMove then
    begin
      FBoard.PlayFast(PassMove);
      Inc(passes);
    end
    else
    begin
      FBoard.PlayFast(p);
      passes := 0;
      if FAMAF[p] = 0 then
      begin
        if ((moves and 1) = 0) then
        begin
          if startToMove = BBlack then FAMAF[p] := 1 else FAMAF[p] := -1;
        end
        else
        begin
          if startToMove = BBlack then FAMAF[p] := -1 else FAMAF[p] := 1;
        end;
      end;
    end;
    Inc(moves);
  end;
  area := FBoard.AreaDiff;
  if FBoard.ToMove = BBlack then s := area else s := -area;
  if FBoard.ToMove <> startToMove then s := -s;
  Result := s;
end;

procedure TMctsEngine.RestorePath(depth: Integer);
begin
  while FPathLen > depth do
  begin
    Dec(FPathLen);
    FBoard.LoadState(FSnaps[FPathLen]);
  end;
end;

procedure TMctsEngine.Update;
var
  level, c, v, i: Integer;
  score: Integer;
  val: Double;
begin
  score := FScoreForUpdate;
  val := FValueForUpdate;
  if level = 0 then     // 只在根节点累计绝对目差
  begin
    FRootMarginSum := FRootMarginSum + score;
    Inc(FRootMarginN);
  end;
  for level := FPathLen - 1 downto 0 do
  begin
    i := FPath[level];
    FNodes[i].Wins := FNodes[i].Wins + val;
    if FNodes[i].ToMove = BBlack then v := 1 else v := -1;
    c := FNodes[i].FirstChild;
    while c > 0 do
    begin
      if FNodes[c].Move <> PassMove then
        if FAMAF[FNodes[c].Move] = v then
        begin
          if score > 0 then Inc(FNodes[c].AWins);
          Inc(FNodes[c].AVisits);
        end;
      c := FNodes[c].NextSibling;
    end;
    score := -score;
    val := 1 - val;
  end;
end;

function TMctsEngine.GenMove: Integer;
var
  tD: Double;
  sims, depth, node, child, passes, best, bv, i: Integer;
  nTie, k: Integer;
  score, mAdj: Integer;
  wr, meanM: Double;
  d: Double;
  c: Integer;
begin
  FBoard.SaveState(FRootState);
  FPathLen := 0;
  FillChar(FAMAF, SizeOf(FAMAF), 0);
  if FConfig.TimeLimitMs > 0 then
    FDeadline := NowSec + FConfig.TimeLimitMs / 1000.0
  else
    FDeadline := 1.0e18;
  FTimeUp := False;
  if not FNodes[FRoot].Expanded then Expand(FRoot);

  FTimeDescent := 0; FTimeExpand := 0; FTimePlayout := 0; FTimeUpdate := 0;
  FAvgM := 0;
  FRootMarginSum := 0; FRootMarginN := 0;
  sims := 0;
  while (sims < FConfig.Sims) do
  begin
    // --- 下降 ---
    tD := NowSec;
    node := FRoot;
    depth := 1;
    FPath[0] := FRoot;
    Inc(FNodes[node].Visits);
    passes := 0;
    while FNodes[node].Expanded and (passes < 2) and (depth < MaxDepth) do
    begin
      child := SelectChild(node);
      FBoard.SaveState(FSnaps[depth - 1]);
      FBoard.PlayFast(FNodes[child].Move);
      if FNodes[child].Move <> PassMove then
      begin
        if FAMAF[FNodes[child].Move] = 0 then
          if FNodes[node].ToMove = BBlack then FAMAF[FNodes[child].Move] := 1
          else FAMAF[FNodes[child].Move] := -1;
      end;
      node := child;
      Inc(FNodes[node].Visits);
      FPath[depth] := node; Inc(depth);
      if FNodes[node].Move = PassMove then Inc(passes) else passes := 0;
    end;
    FPathLen := depth;
    FTimeDescent := FTimeDescent + (NowSec - tD);
    // --- 展开 ---
    tD := NowSec;
    if (not FNodes[node].Expanded) and (FNodes[node].Visits >= FConfig.ExpandVisits) then
      Expand(node);
    FTimeExpand := FTimeExpand + (NowSec - tD);
    // --- 模拟 ---
    tD := NowSec;
    score := Playout;
    FTimePlayout := FTimePlayout + (NowSec - tD);
    FScoreForUpdate := score;
    // 相对基线的目差 -> 0..1: 只看「比本局面的平均结果好还是差」,
    // 随机模拟的系统性偏置(贴目、先手)自动抵消, 不会因为「总是判输」而失去区分度
    if sims = 0 then
      FAvgM := score
    else
      FAvgM := FAvgM * 0.98 + score * 0.02;
    if FConfig.CenterValue then
    begin
      d := score - FAvgM;
      FValueForUpdate := 0.5 + 0.5 * (d / (Abs(d) + 4.0));
    end
    else if score > 0 then
      FValueForUpdate := 1.0
    else if score < 0 then
      FValueForUpdate := 0.0
    else
      FValueForUpdate := 0.5;
    tD := NowSec;
    Update;
    RestorePath(0);
    FTimeUpdate := FTimeUpdate + (NowSec - tD);
    Inc(sims);
    if (sims and 31) = 0 then
      if NowSec >= FDeadline then FTimeUp := True;
    if FTimeUp then Break;
  end;
  FSims := sims;

  // --- 选点: 访问次数最多的子节点 ---
  best := NullMove;
  bv := -1;
  c := FNodes[FRoot].FirstChild;
  while c > 0 do
  begin
    if FNodes[c].Visits > bv then bv := FNodes[c].Visits;
    c := FNodes[c].NextSibling;
  end;
  // 访问数打平时随机挑一个: 空盘上所有点完全对称, 严格取第一个会永远走 A1
  if bv > 0 then
  begin
    nTie := 0;
    c := FNodes[FRoot].FirstChild;
    while c > 0 do
    begin
      if FNodes[c].Visits = bv then Inc(nTie);
      c := FNodes[c].NextSibling;
    end;
    k := FRand.Next(nTie);
    c := FNodes[FRoot].FirstChild;
    while c > 0 do
    begin
      if FNodes[c].Visits = bv then
      begin
        if k = 0 then
        begin
          best := FNodes[c].Move;
          Break;
        end;
        Dec(k);
      end;
      c := FNodes[c].NextSibling;
    end;
  end;
  if FRootMarginN > 0 then
  begin
    meanM := FRootMarginSum / FRootMarginN;
    if FBoard.ToMove = BBlack then meanM := meanM - FBoard.Komi
    else meanM := meanM + FBoard.Komi;
    wr := 0.5 + 0.5 * (meanM / (Abs(meanM) + 6.0));
  end
  else
    wr := 0.5;
  FWinRate := wr;
  FBestMove := best;
  // 认输判定
  if (best = PassMove) and (wr < FConfig.ResignWinRate) then
    best := ResignMove;
  FBoard.LoadState(FRootState);
  Result := best;
end;

function TMctsEngine.TopMoves(count: Integer): TMoveInfoArr;
var
  c, i, j, n: Integer;
  list: array of TMoveInfo;
  t: TMoveInfo;
  v: Double;
begin
  SetLength(list, 0);
  c := FNodes[FRoot].FirstChild;
  while c > 0 do
  begin
    SetLength(list, Length(list) + 1);
    with list[High(list)] do
    begin
      Move := FNodes[c].Move;
      Visits := FNodes[c].Visits;
      if Visits > 0 then WinRate := 1 - FNodes[c].Wins / Visits else WinRate := 0;
      Prior := FNodes[c].PriorW / FNodes[c].PriorV;
    end;
    c := FNodes[c].NextSibling;
  end;
  // 按访问次数排序
  for i := 0 to High(list) do
    for j := i + 1 to High(list) do
      if list[j].Visits > list[i].Visits then
      begin
        t := list[i]; list[i] := list[j]; list[j] := t;
      end;
  n := Min(count, Length(list));
  SetLength(Result, n);
  for i := 0 to n - 1 do Result[i] := list[i];
end;

procedure TMctsEngine.EstimateOwner(iterations: Integer);
var
  i, p, j: Integer;
  own: array[0..MaxPts - 1] of Byte;
  st: TBoardState;
  passes, moves: Integer;
  pm: Integer;
begin
  for p := 0 to MaxPts - 1 do FOwner[p] := 0;
  if iterations <= 0 then Exit;
  FBoard.SaveState(st);
  for i := 1 to iterations do
  begin
    FBoard.LoadState(st);
    passes := 0; moves := 0;
    while (passes < 2) and (moves < FConfig.MaxPlayout) do
    begin
      pm := GenPlayoutMove;
      if pm = PassMove then begin FBoard.PlayFast(PassMove); Inc(passes); end
      else begin FBoard.PlayFast(pm); passes := 0; end;
      Inc(moves);
    end;
    FBoard.OwnerMap(own);
    for p := 0 to MaxPts - 1 do
      if own[p] = BBlack then FOwner[p] := FOwner[p] + 1
      else if own[p] = BWhite then FOwner[p] := FOwner[p] - 1;
  end;
  for p := 0 to MaxPts - 1 do FOwner[p] := FOwner[p] / iterations;
  FBoard.LoadState(st);
end;

function TMctsEngine.OwnerAt(p: TPoint): Double;
begin
  if (p < 0) or (p >= MaxPts) then Exit(0);
  Result := FOwner[p];
end;

function TMctsEngine.BenchMoves(n: Integer): Double;
var
  i: Integer;
  t0: Double;
begin
  FBoard.SaveState(FRootState);
  DbgMoves := 0;
  t0 := NowSec;
  for i := 1 to n do
    GenPlayoutMove;
  Result := n / (NowSec - t0);
  FBoard.LoadState(FRootState);
end;

function TMctsEngine.BenchPlayouts(n: Integer): Double;
var
  i: Integer;
  t0: Double;
  sc: Integer;
begin
  FBoard.SaveState(FRootState);
  t0 := NowSec;
  for i := 1 to n do
  begin
    FillChar(FAMAF, SizeOf(FAMAF), 0);
    sc := Playout;
    FBoard.LoadState(FRootState);
  end;
  Result := n / (NowSec - t0);
end;

function TMctsEngine.RootVisits: Integer;
begin
  Result := FNodes[FRoot].Visits;
end;

end.
