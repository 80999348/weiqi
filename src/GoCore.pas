unit GoCore;
{ ==============================================================================
  GoCore - Delphi 围棋规则内核
  ------------------------------------------------------------------------------
  棋盘: 2..19 路任意尺寸 (9/13/19 常用)，内部使用带边界的填充坐标。
  规则: 中国规则 / 面积计分 (Tromp-Taylor)，简单劫 + 可选位置超级劫。
  结构: 循环链 + 气数缓存，提子与连接为近似 O(1)；Zobrist 哈希；状态快照。
  参考: 规则语义对照 GNU Go / Tromp-Taylor；数据结构参考 Pachi / michi。
  ============================================================================== }

{$IFDEF FPC}{$MODE DELPHI}{$ENDIF}
{$R-}{$Q-}{$H+}

interface

uses
  SysUtils, Math, Classes;

const
  MaxBoard = 19;
  // 带一圈边界的填充坐标容量: (19+2)^2 = 441
  MaxPts   = (MaxBoard + 2) * (MaxBoard + 2);

  BEmpty = 0;
  BBlack = 1;
  BWhite = 2;
  BWall  = 3;                          // 界外
  BMark  = 7;                          // 合并时临时占位标记

  PassMove   = -1;
  ResignMove = -2;
  NullMove   = -3;

type
  TStones = array[0..MaxPts - 1] of Byte;
  TChainArr = array[0..MaxPts - 1] of Integer;
  TIntArr = array of Integer;
  TPoint  = Integer;

  { 局面快照：棋子 + 链结构 + 元信息，载入为纯内存拷贝(约 7.5KB) }
  TBoardState = record
    Stones: TStones;
    ChainOf: TChainArr;
    ChainNext: TChainArr;
    LibCnt: TChainArr;
    Lib1: TChainArr;
    ChainSize: TChainArr;
    Ko, Last, Last2: Integer;
    ToMove: Byte;
    Hash: UInt64;
    CapB, CapW: Integer;
    MoveNo: Integer;
    Passes: Integer;
  end;

  TBoard = class
  private
    FSize: Integer;
    FPW: Integer;                      // 填充宽度 = Size + 2
    FStone: TStones;
    FChainOf: TChainArr;
    FChainNext: TChainArr;
    FLibCnt: TChainArr;
    FLib1: TChainArr;
    FChainSize: TChainArr;
    FStampArr: array[0..MaxPts - 1] of Integer;
    FStamp: Integer;
    FNbr: array[0..MaxPts - 1, 0..3] of SmallInt;
    FPoints: array[0..MaxPts - 1] of Integer;
    FPointCount: Integer;
    FKo, FLast, FLast2: Integer;
    FToMove: Byte;
    FHash: UInt64;
    FCapB, FCapW: Integer;
    FMoveNo: Integer;
    FPasses: Integer;
    FKomi: Double;
    FSuperko: Boolean;
    FHistory: array of TBoardState;
    FHistLen: Integer;
    procedure BuildChains;
    procedure RecountLibs(root: Integer);
    function  MergeChains(r1, r2: Integer): Integer;
    function  CaptureGroup(root: Integer): Integer;
    procedure DoPlay(p: TPoint);
    procedure PushHistory;
    function  NeighborDiag(p, idx: Integer): TPoint;
  public
    constructor Create(ASize: Integer = 19; AKomi: Double = 7.5);
    procedure Reset;
    // --- 坐标 ---
    function  Pt(x, y: Integer): TPoint; inline;             // y=0 为最上面一行
    function  XOf(p: TPoint): Integer; inline;
    function  YOf(p: TPoint): Integer; inline;
    function  OnBoard(p: TPoint): Boolean; inline;
    function  LibsAt(p: TPoint): Integer; inline;
    function  PointAt(i: Integer): TPoint; inline;
    function  CanPlay(p: TPoint; strict: Boolean): Boolean;   // 合法 + 不填真眼 + 非自紧气
    // --- 读取 ---
    function  StoneAt(p: TPoint): Byte; inline;
    function  NeighborOf(p, idx: Integer): TPoint; inline;
    function  GroupLiberties(p: TPoint): Integer;
    function  GroupSize(p: TPoint): Integer;
    function  GroupStones(p: TPoint): TIntArr;
    function  IsEyeShape(p: TPoint): Byte;
    function  IsSinglePointEye(p: TPoint; color: Byte): Boolean;
    function  IsTrueEye(p: TPoint; color: Byte): Boolean;
    // --- 规则 ---
    function  WouldBeSuicide(p: TPoint): Boolean;
    function  IsLegal(p: TPoint): Boolean;
    function  IsSelfAtari(p: TPoint): Boolean;
    function  IsRepeat(p: TPoint): Boolean;
    function  LegalMoves(includeEyes: Boolean = False): TIntArr;
    function  Play(p: TPoint): Boolean;                      // PassMove = 弃着
    function  PlayFast(p: TPoint): Boolean;                  // 搜索用: 不入历史、不查超级劫
    function  AreaDiff: Integer;                             // 黑面积 - 白面积 (整数, 不含贴目)
    procedure OwnerMap(var own: array of Byte);               // 0 中立, 1 黑, 2 白
    procedure Undo;
    procedure Pass;
    function  UndoAvailable: Boolean;
    function  GameOver: Boolean;        // 连续两次停一手
    procedure ForceToMove(c: Byte);     // GTP 用: 指定行棋方
    function  Snapshot: TBoardState;    // 供跨线程复制
    // --- 状态存取 ---
    procedure SaveState(out S: TBoardState);
    procedure LoadState(const S: TBoardState);
    function  Clone: TBoard;
    function  CheckIntegrity: string;   // 调试: 与从棋子重建的链状态比较，返回错误描述
    // --- 计分 ---
    function  Score(out BlackArea, WhiteArea: Integer): Double;
    function  ScoreWithDead(const Dead: array of Byte; out BlackArea, WhiteArea: Integer): Double;
    function  ScoreString: string;
    // --- 文本 ---
    function  CoordToStr(p: TPoint): string;
    function  StrToCoord(const s: string): TPoint;
    function  SGFCoord(p: TPoint): string;
    function  SGFToCoord(const s: string): TPoint;
    function  BoardString: string;
    // --- 属性 ---
    property Size: Integer read FSize;
    property Komi: Double read FKomi write FKomi;
    property ToMove: Byte read FToMove;
    property Ko: Integer read FKo;
    property LastMove: Integer read FLast;
    property MoveNumber: Integer read FMoveNo;
    property Hash: UInt64 read FHash;
    property Passes: Integer read FPasses;
    property CapturesB: Integer read FCapB;
    property CapturesW: Integer read FCapW;
    property Superko: Boolean read FSuperko write FSuperko;
    property PointCount: Integer read FPointCount;
  end;

function ColorName(c: Byte): string;
function OtherColor(c: Byte): Byte;
function StoneChar(c: Byte; upper: Boolean = False): Char;
procedure GoInit;

implementation

var
  GZob: array[0..MaxPts - 1, 0..1] of UInt64;
  GZobSide: UInt64;
  GInited: Boolean = False;
  GNbr: array[0..MaxBoard + 2, 0..MaxPts - 1, 0..3] of SmallInt;
  GNbrDiag: array[0..MaxBoard + 2, 0..MaxPts - 1, 0..3] of SmallInt;

procedure GoInit;
var
  i, j, pw, p, x, y: Integer;
  s: UInt64;
begin
  if GInited then Exit;
  s := UInt64(88172645463325252);
  for i := 0 to MaxPts - 1 do
    for j := 0 to 1 do
    begin
      s := s xor (s shl 13); s := s xor (s shr 7); s := s xor (s shl 17);
      GZob[i][j] := s;
    end;
  s := s xor (s shl 13); s := s xor (s shr 7); s := s xor (s shl 17);
  GZobSide := s;
  // 邻接表: 只有填充区域 [1..pw-2] 内的点才是棋盘点，边界环一律视为不可达(-1)
  for pw := 3 to MaxBoard + 2 do
    for y := 0 to pw - 1 do
      for x := 0 to pw - 1 do
      begin
        p := y * pw + x;
        if (x >= 2) and (x <= pw - 1) then GNbr[pw][p][0] := p - 1 else GNbr[pw][p][0] := -1;
        if (x + 1 >= 1) and (x + 1 <= pw - 2) then GNbr[pw][p][1] := p + 1 else GNbr[pw][p][1] := -1;
        if (y >= 2) and (y <= pw - 1) then GNbr[pw][p][2] := p - pw else GNbr[pw][p][2] := -1;
        if (y + 1 >= 1) and (y + 1 <= pw - 2) then GNbr[pw][p][3] := p + pw else GNbr[pw][p][3] := -1;
        if (GNbr[pw][p][0] >= 0) and (GNbr[pw][p][2] >= 0) then GNbrDiag[pw][p][0] := p - pw - 1 else GNbrDiag[pw][p][0] := -1;
        if (GNbr[pw][p][1] >= 0) and (GNbr[pw][p][2] >= 0) then GNbrDiag[pw][p][1] := p - pw + 1 else GNbrDiag[pw][p][1] := -1;
        if (GNbr[pw][p][0] >= 0) and (GNbr[pw][p][3] >= 0) then GNbrDiag[pw][p][2] := p + pw - 1 else GNbrDiag[pw][p][2] := -1;
        if (GNbr[pw][p][1] >= 0) and (GNbr[pw][p][3] >= 0) then GNbrDiag[pw][p][3] := p + pw + 1 else GNbrDiag[pw][p][3] := -1;
      end;
  GInited := True;
end;

function OtherColor(c: Byte): Byte;
begin
  Result := 3 - c;
end;

function ColorName(c: Byte): string;
begin
  case c of
    BBlack: Result := '黑';
    BWhite: Result := '白';
  else
    Result := '空';
  end;
end;

function StoneChar(c: Byte; upper: Boolean): Char;
begin
  case c of
    BBlack: if upper then Result := 'X' else Result := 'x';
    BWhite: if upper then Result := 'O' else Result := 'o';
  else
    Result := '.';
  end;
end;

{ TBoard }

constructor TBoard.Create(ASize: Integer; AKomi: Double);
begin
  inherited Create;
  GoInit;
  if ASize < 2 then ASize := 2;
  if ASize > MaxBoard then ASize := MaxBoard;
  FSize := ASize;
  FPW := ASize + 2;
  FKomi := AKomi;
  Reset;
end;

procedure TBoard.Reset;
var
  i, j, x, y: Integer;
begin
  for i := 0 to MaxPts - 1 do
    for j := 0 to 3 do
      FNbr[i][j] := GNbr[FPW][i][j];
  FPointCount := 0;
  for y := 0 to FSize - 1 do
    for x := 0 to FSize - 1 do
    begin
      FPoints[FPointCount] := (y + 1) * FPW + (x + 1);
      Inc(FPointCount);
    end;
  FillChar(FStone, SizeOf(FStone), BWall);
  for y := 0 to FSize - 1 do
    for x := 0 to FSize - 1 do
      FStone[(y + 1) * FPW + (x + 1)] := BEmpty;
  for i := 0 to MaxPts - 1 do
  begin
    FChainOf[i] := -1;
    FChainNext[i] := -1;
    FLibCnt[i] := 0;
    FLib1[i] := -1;
    FChainSize[i] := 0;
  end;
  FStamp := 1;
  FillChar(FStampArr, SizeOf(FStampArr), 0);
  FKo := NullMove; FLast := NullMove; FLast2 := NullMove;
  FToMove := BBlack;
  FHash := 0;
  FCapB := 0; FCapW := 0;
  FMoveNo := 0;
  FPasses := 0;
  FHistLen := 0;
end;

function TBoard.Pt(x, y: Integer): TPoint;
begin
  Result := (y + 1) * FPW + (x + 1);
end;

function TBoard.XOf(p: TPoint): Integer;
begin
  Result := p mod FPW - 1;
end;

function TBoard.YOf(p: TPoint): Integer;
begin
  Result := p div FPW - 1;
end;

function TBoard.OnBoard(p: TPoint): Boolean;
begin
  if (p < 0) or (p >= MaxPts) then Exit(False);
  Result := (FStone[p] <> BWall);
end;

function TBoard.StoneAt(p: TPoint): Byte;
begin
  if (p < 0) or (p >= MaxPts) then
    Result := BWall
  else
    Result := FStone[p];
end;

function TBoard.NeighborOf(p, idx: Integer): TPoint;
begin
  Result := FNbr[p][idx];
end;

function TBoard.PointAt(i: Integer): TPoint;
begin
  Result := FPoints[i];
end;

function TBoard.CanPlay(p: TPoint; strict: Boolean): Boolean;
var
  i, q, g, root, libs, oppDiag: Integer;
  c: Byte;
  allOwn: Boolean;
begin
  Result := False;
  if FStone[p] <> BEmpty then Exit;
  if p = FKo then Exit;
  c := FToMove;
  allOwn := True;
  root := -1;
  libs := 0;
  for i := 0 to 3 do
  begin
    q := FNbr[p][i];
    if q < 0 then Continue;
    case FStone[q] of
      BEmpty: Exit(True);
      BBlack, BWhite:
        if FStone[q] = c then
        begin
          if root < 0 then
          begin
            root := FChainOf[q];
            libs := FLibCnt[root];
          end
          else if FChainOf[q] <> root then
            Inc(libs, FLibCnt[FChainOf[q]]);
        end
        else
        begin
          allOwn := False;
          if FLibCnt[FChainOf[q]] = 1 then Exit(True);   // 可提子
        end;
    else
      allOwn := False;
    end;
  end;
  if (root >= 0) then
  begin
    if libs > 1 then Exit(True);          // 连接后仍有气
    if (not strict) and (libs >= 1) and not allOwn then Exit(True);
  end;
  Result := False;                        // 自杀 / 自紧气 / 填真眼
end;

function TBoard.LibsAt(p: TPoint): Integer;
begin
  Result := FLibCnt[FChainOf[p]];
end;

function TBoard.NeighborDiag(p, idx: Integer): TPoint;
begin
  Result := GNbrDiag[FPW][p][idx];
end;

procedure TBoard.BuildChains;
var
  p, q, root, i, nlib, top, d: Integer;
  stack: array[0..MaxPts - 1] of Integer;
  c: Byte;
begin
  for i := 0 to MaxPts - 1 do
  begin
    FChainOf[i] := -1;
    FChainNext[i] := -1;
    FLibCnt[i] := 0;
    FLib1[i] := -1;
    FChainSize[i] := 0;
  end;
  for p := 0 to MaxPts - 1 do
  begin
    c := FStone[p];
    if (c <> BBlack) and (c <> BWhite) then Continue;
    if FChainOf[p] >= 0 then Continue;
    Inc(FStamp);
    if FStamp >= MaxInt - 1000 then
    begin
      FillChar(FStampArr, SizeOf(FStampArr), 0);
      FStamp := 1;
    end;
    root := p;
    FChainOf[p] := root;
    FChainNext[p] := p;
    FChainSize[root] := 1;
    nlib := 0; FLib1[p] := -1;
    top := 0;
    stack[top] := p; Inc(top);
    while top > 0 do
    begin
      Dec(top);
      q := stack[top];
      for i := 0 to 3 do
      begin
        d := GNbr[FPW][q][i];
        if d < 0 then Continue;
        if FStone[d] = BEmpty then
        begin
          if FStampArr[d] <> FStamp then
          begin
            FStampArr[d] := FStamp;
            Inc(FLibCnt[root]);
            if FLib1[root] < 0 then FLib1[root] := d;
          end;
        end
        else if (FStone[d] = c) and (FChainOf[d] < 0) then
        begin
          FChainOf[d] := root;
          FChainNext[d] := FChainNext[root];
          FChainNext[root] := d;
          Inc(FChainSize[root]);
          stack[top] := d; Inc(top);
        end;
      end;
    end;
  end;
end;

procedure TBoard.RecountLibs(root: Integer);
var
  s, d, i: Integer;
begin
  Inc(FStamp);
  if FStamp >= MaxInt - 1000 then
  begin
    FillChar(FStampArr, SizeOf(FStampArr), 0);
    FStamp := 1;
  end;
  FLibCnt[root] := 0;
  FLib1[root] := -1;
  s := root;
  repeat
    for i := 0 to 3 do
    begin
      d := GNbr[FPW][s][i];
      if d < 0 then Continue;
      if FStone[d] = BEmpty then
        if FStampArr[d] <> FStamp then
        begin
          FStampArr[d] := FStamp;
          Inc(FLibCnt[root]);
          if FLib1[root] < 0 then FLib1[root] := d;
        end;
    end;
    s := FChainNext[s];
  until s = root;
end;

{ 合并两个链，返回存活链头。总是把小链并入大链，气数增量更新：
  libs = libsBig + libsSmall - (同时贴着两链的空点数) }
function TBoard.MergeChains(r1, r2: Integer): Integer;
var
  big, small, s, d, e, e2, i, libs: Integer;
  c: Byte;
  shared: Boolean;
begin
  if FChainSize[r2] > FChainSize[r1] then
  begin big := r2; small := r1; end
  else
  begin big := r1; small := r2; end;
  c := FStone[big];
  libs := FLibCnt[big] + FLibCnt[small];
  // 统计两链共享的空点（用临时标记去重，不需额外内存）
  s := small;
  repeat
    for i := 0 to 3 do
    begin
      d := FNbr[s][i];
      if d < 0 then Continue;
      if FStone[d] <> BEmpty then Continue;
      shared := False;
      for e := 0 to 3 do
      begin
        e2 := FNbr[d][e];
        if e2 < 0 then Continue;
        if FStone[e2] = c then
          if FChainOf[e2] = big then
          begin shared := True; Break; end;
      end;
      if shared then
      begin
        FStone[d] := BMark;
        Dec(libs);
        if libs < 0 then libs := 0;
      end;
    end;
    s := FChainNext[s];
  until s = small;
  // 还原临时标记，同时更新 ChainOf
  s := small;
  repeat
    for i := 0 to 3 do
    begin
      d := FNbr[s][i];
      if d >= 0 then
        if FStone[d] = BMark then FStone[d] := BEmpty;
    end;
    s := FChainNext[s];
  until s = small;
  // 链接小链到大链
  s := small;
  repeat
    FChainOf[s] := big;
    s := FChainNext[s];
  until s = small;
  i := FChainNext[small];
  FChainNext[small] := FChainNext[big];
  FChainNext[big] := i;
  FLibCnt[big] := libs;
  Inc(FChainSize[big], FChainSize[small]);
  FChainSize[small] := 0;
  if FLib1[big] < 0 then FLib1[big] := FLib1[small];
  Result := big;
end;

function TBoard.CaptureGroup(root: Integer): Integer;
var
  s, nx: Integer;
  c: Byte;
begin
  Result := 0;
  c := FStone[root];
  s := root;
  repeat
    nx := FChainNext[s];
    FStone[s] := BEmpty;
    FHash := FHash xor GZob[s][c - 1];
    FChainOf[s] := -1;
    FChainNext[s] := -1;
    FLibCnt[s] := 0;
    FChainSize[s] := 0;
    Inc(Result);
    s := nx;
  until s = root;
end;

function TBoard.WouldBeSuicide(p: TPoint): Boolean;
var
  i, q, g: Integer;
  c: Byte;
begin
  c := FToMove;
  for i := 0 to 3 do
  begin
    q := GNbr[FPW][p][i];
    if q < 0 then Continue;
    if FStone[q] = BEmpty then Exit(False);
    if FStone[q] = c then
    begin
      if FLibCnt[FChainOf[q]] > 1 then Exit(False);
    end
    else
    begin
      g := FChainOf[q];
      if FLibCnt[g] = 1 then Exit(False);
    end;
  end;
  Result := True;
end;

function TBoard.IsRepeat(p: TPoint): Boolean;
var
  h: UInt64;
  i: Integer;
begin
  if not FSuperko then Exit(False);
  h := (FHash xor GZob[p][FToMove - 1]) xor GZobSide;
  for i := 0 to FHistLen - 1 do
    if FHistory[i].Hash = h then Exit(True);
  Result := False;
end;

function TBoard.IsLegal(p: TPoint): Boolean;
begin
  if p = PassMove then Exit(True);
  if not OnBoard(p) then Exit(False);
  if FStone[p] <> BEmpty then Exit(False);
  if p = FKo then Exit(False);
  if WouldBeSuicide(p) then Exit(False);
  if IsRepeat(p) then Exit(False);
  Result := True;
end;

function TBoard.IsSelfAtari(p: TPoint): Boolean;
var
  i, q, g, root, libs: Integer;
  c: Byte;
begin
  if FStone[p] <> BEmpty then Exit(False);
  c := FToMove;
  root := -1;
  for i := 0 to 3 do
  begin
    q := GNbr[FPW][p][i];
    if q < 0 then Continue;
    if FStone[q] = BEmpty then Exit(False);
    if FStone[q] <> c then
    begin
      g := FChainOf[q];
      if FLibCnt[g] = 1 then Exit(False);
    end
    else
      root := FChainOf[q];
  end;
  if root < 0 then Exit(True);
  libs := FLibCnt[root];
  for i := 0 to 3 do
  begin
    q := GNbr[FPW][p][i];
    if q < 0 then Continue;
    if (FStone[q] = c) and (FChainOf[q] <> root) then
      Inc(libs, FLibCnt[FChainOf[q]]);
  end;
  Result := libs <= 1;
end;

function TBoard.GroupLiberties(p: TPoint): Integer;
begin
  if (p < 0) or (p >= MaxPts) then Exit(0);
  if (FStone[p] <> BBlack) and (FStone[p] <> BWhite) then Exit(0);
  if FChainOf[p] < 0 then Exit(0);
  Result := FLibCnt[FChainOf[p]];
end;

function TBoard.GroupSize(p: TPoint): Integer;
begin
  Result := 0;
  if (p < 0) or (p >= MaxPts) then Exit;
  if (FStone[p] <> BBlack) and (FStone[p] <> BWhite) then Exit;
  if FChainOf[p] < 0 then Exit;
  Result := FChainSize[FChainOf[p]];
end;

function TBoard.GroupStones(p: TPoint): TIntArr;
var
  s, n: Integer;
begin
  SetLength(Result, 0);
  if (p < 0) or (p >= MaxPts) then Exit;
  if (FStone[p] <> BBlack) and (FStone[p] <> BWhite) then Exit;
  if FChainOf[p] < 0 then Exit;
  n := GroupSize(p);
  SetLength(Result, n);
  n := 0;
  s := FChainOf[p];
  repeat
    Result[n] := s; Inc(n);
    s := FChainNext[s];
  until s = FChainOf[p];
end;

function TBoard.IsEyeShape(p: TPoint): Byte;
var
  i, q: Integer;
  c: Byte;
begin
  Result := BEmpty;
  c := BEmpty;
  for i := 0 to 3 do
  begin
    q := GNbr[FPW][p][i];
    if q < 0 then Continue;
    if FStone[q] = BEmpty then Exit(BEmpty);
    if c = BEmpty then c := FStone[q]
    else if FStone[q] <> c then Exit(BEmpty);
  end;
  Result := c;
end;

function TBoard.IsSinglePointEye(p: TPoint; color: Byte): Boolean;
var
  i, q: Integer;
  oppCount: Integer;
begin
  Result := False;
  if (p < 0) or (p >= MaxPts) or (FStone[p] <> BEmpty) then Exit;
  if IsEyeShape(p) <> color then Exit;
  oppCount := 0;
  for i := 0 to 3 do
  begin
    q := GNbrDiag[FPW][p][i];
    if q < 0 then
    begin
      Inc(oppCount);              // 边界视为一个"敌方"
      Continue;
    end;
    if FStone[q] = OtherColor(color) then Inc(oppCount);
  end;
  Result := oppCount < 2;
end;

function TBoard.IsTrueEye(p: TPoint; color: Byte): Boolean;
begin
  Result := IsSinglePointEye(p, color);
end;

function TBoard.LegalMoves(includeEyes: Boolean): TIntArr;
var
  x, y, p, n: Integer;
begin
  SetLength(Result, FSize * FSize + 1);
  n := 0;
  for y := 0 to FSize - 1 do
    for x := 0 to FSize - 1 do
    begin
      p := Pt(x, y);
      if FStone[p] <> BEmpty then Continue;
      if (not includeEyes) and IsTrueEye(p, FToMove) then Continue;
      if p = FKo then Continue;
      if WouldBeSuicide(p) then Continue;
      Result[n] := p; Inc(n);
    end;
  SetLength(Result, n);
end;

procedure TBoard.PushHistory;
begin
  if FHistLen >= Length(FHistory) then
    SetLength(FHistory, FHistLen + 64);
  SaveState(FHistory[FHistLen]);
  Inc(FHistLen);
end;

function TBoard.PlayFast(p: TPoint): Boolean;
begin
  if p = PassMove then
  begin
    Pass;
    Exit(True);
  end;
  if not OnBoard(p) then Exit(False);
  if FStone[p] <> BEmpty then Exit(False);
  if p = FKo then Exit(False);
  if WouldBeSuicide(p) then Exit(False);
  DoPlay(p);
  Result := True;
end;

procedure TBoard.OwnerMap(var own: array of Byte);
var
  p, q, i, d, top, n: Integer;
  region: array[0..MaxPts - 1] of Integer;
  stack: array[0..MaxPts - 1] of Integer;
  touchB, touchW: Boolean;
  o: Byte;
begin
  for p := 0 to MaxPts - 1 do
  begin
    if (FStone[p] = BBlack) or (FStone[p] = BWhite) then own[p] := FStone[p]
    else own[p] := 0;
  end;
  for p := 0 to MaxPts - 1 do
  begin
    if own[p] <> 0 then Continue;
    if FStone[p] <> BEmpty then Continue;
    // 收集整个空区
    n := 0;
    top := 0;
    stack[top] := p; Inc(top);
    own[p] := 4;                          // 4 = 已访问待定
    region[n] := p; Inc(n);
    touchB := False; touchW := False;
    while top > 0 do
    begin
      Dec(top);
      q := stack[top];
      for i := 0 to 3 do
      begin
        d := FNbr[q][i];
        if d < 0 then Continue;
        if own[d] = 4 then Continue;
        if FStone[d] = BEmpty then
        begin
          own[d] := 4;
          stack[top] := d; Inc(top);
          if n < MaxPts then
          begin
            region[n] := d; Inc(n);
          end;
        end
        else if FStone[d] = BBlack then touchB := True
        else if FStone[d] = BWhite then touchW := True;
      end;
    end;
    if touchB and not touchW then o := 1
    else if touchW and not touchB then o := 2
    else o := 4;
    for i := 0 to n - 1 do own[region[i]] := o;
  end;
end;

function TBoard.AreaDiff: Integer;
var
  p, nB, nW: Integer;
  own: array[0..MaxPts - 1] of Byte;
begin
  OwnerMap(own);
  nB := 0; nW := 0;
  for p := 0 to MaxPts - 1 do
    case own[p] of
      1: Inc(nB);
      2: Inc(nW);
    end;
  Result := nB - nW;
end;

function TBoard.Play(p: TPoint): Boolean;
begin
  if p = PassMove then
  begin
    PushHistory;
    Pass;
    Exit(True);
  end;
  if not IsLegal(p) then Exit(False);
  PushHistory;
  DoPlay(p);
  Result := True;
end;

procedure TBoard.DoPlay(p: TPoint);
var
  c, opp: Byte;
  i, j, q, g, root, nlib, lib1, captured, capPt, nAdj: Integer;
  adjGroups: array[0..3] of Integer;
  capPts: array[0..MaxPts - 1] of Integer;
  nCap: Integer;
begin
  c := FToMove;
  opp := OtherColor(c);
  FStone[p] := c;
  FChainOf[p] := p;
  FChainNext[p] := p;
  FChainSize[p] := 1;
  FHash := FHash xor GZob[p][c - 1];
  nlib := 0; lib1 := -1;
  for i := 0 to 3 do
  begin
    q := FNbr[p][i];
    if q < 0 then Continue;
    if FStone[q] = BEmpty then
    begin
      Inc(nlib);
      if lib1 < 0 then lib1 := q;
    end;
  end;
  FLibCnt[p] := nlib;
  FLib1[p] := lib1;
  // 1) 相邻对方组减气
  nAdj := 0;
  for i := 0 to 3 do
  begin
    q := FNbr[p][i];
    if q < 0 then Continue;
    if FStone[q] = opp then
    begin
      g := FChainOf[q];
      j := 0;
      while (j < nAdj) and (adjGroups[j] <> g) do Inc(j);
      if j = nAdj then
      begin
        adjGroups[nAdj] := g; Inc(nAdj);
        Dec(FLibCnt[g]);
      end;
    end;
  end;
  // 2) 提子（先收集被提点，链结构在提子后会被清掉）
  captured := 0; capPt := NullMove; nCap := 0;
  for j := 0 to nAdj - 1 do
    if FLibCnt[adjGroups[j]] = 0 then
    begin
      g := adjGroups[j];
      if (capPt = NullMove) and (FChainSize[g] = 1) then capPt := g;
      q := g;
      repeat
        if nCap < MaxPts then
        begin
          capPts[nCap] := q; Inc(nCap);
        end;
        q := FChainNext[q];
      until q = g;
      Inc(captured, CaptureGroup(g));
    end;
  // 3) 被提空点给周围各方加气（每个空点是一口气）
  for j := 0 to nCap - 1 do
  begin
    q := capPts[j];
    for i := 0 to 3 do
    begin
      g := FNbr[q][i];
      if g < 0 then Continue;
      if (FStone[g] = BBlack) or (FStone[g] = BWhite) then
        Inc(FLibCnt[FChainOf[g]]);
    end;
  end;
  // 4) 合并相邻己方组（小链并入大链，气数增量更新）
  //    注意: p 落子前是这些己方链的一口气, 落子后变成子, 必须先各减 1,
  //    否则 MergeChains 会把 p 当成气重复计入 -> 气数虚高 1 ->
  //    WouldBeSuicide 误判自杀 (曾在 C8 提子处复现)
  root := p;
  nAdj := 0;
  for i := 0 to 3 do
  begin
    q := FNbr[p][i];
    if q < 0 then Continue;
    if FStone[q] = c then
    begin
      g := FChainOf[q];
      j := 0;
      while (j < nAdj) and (adjGroups[j] <> g) do Inc(j);
      if j = nAdj then
      begin
        adjGroups[nAdj] := g; Inc(nAdj);
        Dec(FLibCnt[g]);
        if FLibCnt[g] < 0 then FLibCnt[g] := 0;
      end;
    end;
  end;
  for j := 0 to nAdj - 1 do
  begin
    g := adjGroups[j];
    if g <> root then root := MergeChains(root, g);
  end;
  // 5) 劫
  if (captured = 1) and (FChainSize[root] = 1) and (FLibCnt[root] = 1) then
    FKo := capPt
  else
    FKo := NullMove;
  if captured > 0 then
  begin
    if c = BBlack then Inc(FCapB, captured) else Inc(FCapW, captured);
  end;
  FPasses := 0;
  FLast2 := FLast;
  FLast := p;
  Inc(FMoveNo);
  FToMove := opp;
  FHash := FHash xor GZobSide;
end;

procedure TBoard.Pass;
begin
  FKo := NullMove;
  FLast2 := FLast;
  FLast := PassMove;
  Inc(FMoveNo);
  Inc(FPasses);
  FToMove := OtherColor(FToMove);
  FHash := FHash xor GZobSide;
end;

procedure TBoard.SaveState(out S: TBoardState);
begin
  S.Stones := FStone;
  S.ChainOf := FChainOf;
  S.ChainNext := FChainNext;
  S.LibCnt := FLibCnt;
  S.Lib1 := FLib1;
  S.ChainSize := FChainSize;
  S.Ko := FKo;
  S.Last := FLast;
  S.Last2 := FLast2;
  S.ToMove := FToMove;
  S.Hash := FHash;
  S.CapB := FCapB;
  S.CapW := FCapW;
  S.MoveNo := FMoveNo;
  S.Passes := FPasses;
end;

procedure TBoard.LoadState(const S: TBoardState);
begin
  FStone := S.Stones;
  FChainOf := S.ChainOf;
  FChainNext := S.ChainNext;
  FLibCnt := S.LibCnt;
  FLib1 := S.Lib1;
  FChainSize := S.ChainSize;
  FKo := S.Ko;
  FLast := S.Last;
  FLast2 := S.Last2;
  FToMove := S.ToMove;
  FHash := S.Hash;
  FCapB := S.CapB;
  FCapW := S.CapW;
  FMoveNo := S.MoveNo;
  FPasses := S.Passes;
end;

function TBoard.Clone: TBoard;
var
  st: TBoardState;
begin
  Result := TBoard.Create(FSize, FKomi);
  SaveState(st);
  Result.LoadState(st);
  Result.FSuperko := FSuperko;
end;

function TBoard.CheckIntegrity: string;
var
  tmp: TBoard;
  st: TBoardState;
  i: Integer;
begin
  Result := '';
  tmp := TBoard.Create(FSize, FKomi);
  try
    SaveState(st);
    tmp.LoadState(st);
    for i := 0 to MaxPts - 1 do
    begin
      if (FStone[i] <> BBlack) and (FStone[i] <> BWhite) then Continue;
      if (FChainOf[i] < 0) or (FChainOf[i] >= MaxPts) then
      begin
        Result := Format('%s 链指针无效(%d)', [CoordToStr(i), FChainOf[i]]);
        Exit;
      end;
      if FStone[FChainOf[i]] <> FStone[i] then
      begin
        Result := Format('%s 链头颜色不符', [CoordToStr(i)]);
        Exit;
      end;
      // GroupLiberties 只是读 FLibCnt, 这里必须独立重算才有意义
      if FChainOf[i] = i then
      begin
        tmp.RecountLibs(i);
        if FLibCnt[i] <> tmp.FLibCnt[i] then
        begin
          Result := Format('%s 气数 增量=%d 重算=%d', [CoordToStr(i),
            FLibCnt[i], tmp.FLibCnt[i]]);
          Exit;
        end;
        if FChainSize[i] <> tmp.FChainSize[i] then
        begin
          Result := Format('%s 链大小 增量=%d 重算=%d', [CoordToStr(i),
            FChainSize[i], tmp.FChainSize[i]]);
          Exit;
        end;
      end;
    end;
  finally
    tmp.Free;
  end;
end;

function TBoard.UndoAvailable: Boolean;
begin
  Result := FHistLen > 0;
end;

function TBoard.GameOver: Boolean;
begin
  Result := FPasses >= 2;
end;

procedure TBoard.ForceToMove(c: Byte);
begin
  if c = FToMove then Exit;
  FToMove := c;
  FHash := FHash xor GZobSide;
end;

function TBoard.Snapshot: TBoardState;
begin
  SaveState(Result);
end;

procedure TBoard.Undo;
begin
  if FHistLen <= 0 then Exit;
  Dec(FHistLen);
  LoadState(FHistory[FHistLen]);
end;

function TBoard.Score(out BlackArea, WhiteArea: Integer): Double;
var
  x, y, p, q, i, d, top, n: Integer;
  owner: array[0..MaxPts - 1] of Byte;
  region: array[0..MaxPts - 1] of Integer;
  stack: array[0..MaxPts - 1] of Integer;
  nB, nW: Integer;
  touchB, touchW: Boolean;
  own: Byte;
begin
  for p := 0 to MaxPts - 1 do
    case FStone[p] of
      BBlack: owner[p] := BBlack;
      BWhite: owner[p] := BWhite;
    else
      owner[p] := 0;
    end;
  for y := 0 to FSize - 1 do
    for x := 0 to FSize - 1 do
    begin
      p := Pt(x, y);
      if owner[p] <> 0 then Continue;
      n := 0;
      top := 0; stack[top] := p; Inc(top);
      owner[p] := 4;
      region[n] := p; Inc(n);
      touchB := False; touchW := False;
      while top > 0 do
      begin
        Dec(top);
        q := stack[top];
        for i := 0 to 3 do
        begin
          d := FNbr[q][i];
          if d < 0 then Continue;
          if owner[d] = 4 then Continue;
          if FStone[d] = BEmpty then
          begin
            owner[d] := 4;
            stack[top] := d; Inc(top);
            if n < MaxPts then
            begin
              region[n] := d; Inc(n);
            end;
          end
          else if FStone[d] = BBlack then touchB := True
          else if FStone[d] = BWhite then touchW := True;
        end;
      end;
      if touchB and not touchW then own := BBlack
      else if touchW and not touchB then own := BWhite
      else own := 5;
      for i := 0 to n - 1 do owner[region[i]] := own;
    end;
  nB := 0; nW := 0;
  for p := 0 to MaxPts - 1 do
  begin
    if not OnBoard(p) then Continue;
    if owner[p] = BBlack then Inc(nB)
    else if owner[p] = BWhite then Inc(nW);
  end;
  BlackArea := nB;
  WhiteArea := nW;
  Result := nB - nW - FKomi;
end;

function TBoard.ScoreWithDead(const Dead: array of Byte; out BlackArea,
  WhiteArea: Integer): Double;
var
  save: TStones;
  p: Integer;
begin
  save := FStone;
  for p := 0 to MaxPts - 1 do
    if (p < Length(Dead)) and (Dead[p] <> 0) then
      FStone[p] := BEmpty;
  Result := Score(BlackArea, WhiteArea);
  FStone := save;
  BuildChains;
end;

function TBoard.ScoreString: string;
var
  b, w: Integer;
  d: Double;
begin
  d := Score(b, w);
  if d > 0 then Result := Format('黑胜 %.1f 目', [d])
  else if d < 0 then Result := Format('白胜 %.1f 目', [-d])
  else Result := '和棋';
  Result := Result + Format('  (黑 %d 目 / 白 %d 目, 贴目 %.1f)', [b, w, FKomi]);
end;

function TBoard.CoordToStr(p: TPoint): string;
const
  Cols = 'ABCDEFGHJKLMNOPQRST';
begin
  if p = PassMove then Exit('pass');
  if (p < 0) or (p >= MaxPts) then Exit('?');
  Result := Cols[1 + XOf(p)] + IntToStr(FSize - YOf(p));
end;

function TBoard.StrToCoord(const s: string): TPoint;
const
  Cols = 'ABCDEFGHJKLMNOPQRST';
var
  t: string;
  col, row, i: Integer;
begin
  Result := NullMove;
  t := UpperCase(Trim(s));
  if (t = 'PASS') or (t = '') then Exit(PassMove);
  if Length(t) < 2 then Exit;
  i := Pos(t[1], Cols);
  if i = 0 then Exit;
  col := i - 1;
  if not TryStrToInt(Copy(t, 2, MaxInt), row) then Exit;
  if (col < 0) or (col >= FSize) or (row < 1) or (row > FSize) then Exit;
  Result := Pt(col, FSize - row);
end;

{ SGF 标准坐标: 字母 A..Z 跳过 I，大小写都认（小写是旧写法） }
function TBoard.SGFCoord(p: TPoint): string;
const
  Cols = 'ABCDEFGHJKLMNOPQRST';
begin
  if p = PassMove then Exit('');
  if (p < 0) or (p >= MaxPts) then Exit('tt');
  Result := Cols[1 + XOf(p)] + Cols[1 + YOf(p)];
end;

function TBoard.SGFToCoord(const s: string): TPoint;
var
  x, y: Integer;
  c1, c2: Char;
begin
  Result := NullMove;
  if (s = '') or (s = 'tt') or (s = 'TT') then Exit(PassMove);
  if Length(s) < 2 then Exit;
  c1 := UpCase(s[1]);
  c2 := UpCase(s[2]);
  if (c1 < 'A') or (c1 > 'T') or (c2 < 'A') or (c2 > 'T') then Exit;
  if (c1 = 'I') or (c2 = 'I') then Exit;        // SGF 坐标不出现 I
  x := Ord(c1) - Ord('A');
  y := Ord(c2) - Ord('A');
  if x > 8 then Dec(x);                            // 跳过 I 之后要回补
  if y > 8 then Dec(y);
  if (x < 0) or (x >= FSize) or (y < 0) or (y >= FSize) then Exit;
  Result := Pt(x, y);
end;

function TBoard.BoardString: string;
const
  Cols = 'ABCDEFGHJKLMNOPQRST';
var
  x, y, p: Integer;
  sb: TStringBuilder;
begin
  sb := TStringBuilder.Create;
  try
    for y := 0 to FSize - 1 do
    begin
      sb.Append(Format('%2d ', [FSize - y]));
      for x := 0 to FSize - 1 do
      begin
        p := Pt(x, y);
        if p = FLast then
          sb.Append(string(UpCase(StoneChar(FStone[p]))) + ' ')
        else
          sb.Append(string(StoneChar(FStone[p], False)) + ' ');
      end;
      sb.AppendLine;
    end;
    sb.Append('   ');
    for x := 0 to FSize - 1 do
      sb.Append(Cols[1 + x] + ' ');
    sb.AppendLine;
    Result := sb.ToString;
  finally
    sb.Free;
  end;
end;

initialization
  GoInit;

end.
