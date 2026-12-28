unit GoNet;
{ 卷积神经网络 (策略+价值), 纯 Delphi 实现
  - 输入: NumFeat 个 N×N 平面 (己方/对方/空/上一手/劫/行棋方)
  - 主干: 3×3 卷积 -> 若干残差块
  - 策略头: 1×1 卷积 -> 全连接 -> softmax (N*N+1, 最后一格是停一手)
  - 价值头: 1×1 卷积 -> 全连接 -> tanh
  - 反向传播 + Adam 优化器, 权重可保存/读取 }

interface

uses
  SysUtils, Math, Classes, GoCore, GoUtil;

const
  NetMagic = $474E4554;      // 'GNET'
  NetVersion = 4;
  NumFeat = 5;

type
  TSingleArr = array of Single;

  TNetConfig = record
    Size: Integer;           // 棋盘边长
    Ch: Integer;             // 通道数
    Blocks: Integer;         // 残差块数
    ValueHidden: Integer;    // 价值头隐藏层宽度
  end;

  TGoNet = class
  private
    FCfg: TNetConfig;
    FN: Integer;             // 边长
    FCh: Integer;
    FBlocks: Integer;
    FFeat: Integer;
    FPolicySize: Integer;    // N*N+1
    FW: TSingleArr;          // 全部权重
    FG: TSingleArr;          // 梯度
    FM: TSingleArr;          // Adam 一阶矩
    FV: TSingleArr;          // Adam 二阶矩
    FAdamT: Integer;
    // 偏移表
    FOffConv1W, FOffConv1B: Integer;
    FOffBlockW: array of Integer;      // 每块 convA 的 W 偏移
    FOffBlockB: array of Integer;
    FOffBlockW2: array of Integer;
    FOffBlockB2: array of Integer;
    FOffPolW, FOffPolB: Integer;
    FOffPolFW, FOffPolFB: Integer;
    FOffValW, FOffValB: Integer;
    FOffValFW, FOffValFB: Integer;
    FOffVal2W, FOffVal2B: Integer;
    // 前向缓存 (单样本)
    FC1: TSingleArr;                   // Ch*N*N
    FBlockIn: array of TSingleArr;     // 每块的输入
    FBlockMid: array of TSingleArr;    // convA 输出(ReLU 前)
    FBlockOut: array of TSingleArr;    // 块输出(ReLU 后)
    FPolConv: TSingleArr;              // 2*N*N
    FPolLogit: TSingleArr;             // N*N+1
    FValConv: TSingleArr;              // N*N
    FValH: TSingleArr;                 // ValueHidden
    FFeatBuf: TSingleArr;
    FLastValue: Double;
    FLastPolicy: TSingleArr;
    function  IdxConv1W(oc, ic, k: Integer): Integer;
    function  LayerCount: Integer;
    procedure AdamInit;
  public
    constructor Create(const cfg: TNetConfig);
    class function DefaultConfig(ASize: Integer): TNetConfig;
    procedure RandomInit(rnd: TRand);
    // --- 前向/反向 ---
    procedure ExtractFeatures(b: TBoard; var feat: TSingleArr);
    function  Forward(const feat: TSingleArr): Double;      // 返回价值
    procedure ZeroGrad;
    procedure Backward(const pi: TSingleArr; vTarget: Double);   // 累积梯度
    procedure ApplyAdam(lr: Double; nSamples: Integer);
    // --- 输出 ---
    function  PolicyAt(i: Integer): Double;
    function  PolicyArr: TSingleArr;
    property LastValue: Double read FLastValue;
    // --- 存取 ---
    procedure SaveToFile(const aFile: string);
    procedure LoadFromFile(const aFile: string);
    property Config: TNetConfig read FCfg;
    function  GetWeight(i: Integer): Single;
    procedure SetWeight(i: Integer; v: Single);
    function  GradAt(i: Integer): Single;
    property NumWeights: Integer read LayerCount;
  end;

function PointToPolicy(p: TPoint; N: Integer): Integer;
function PolicyToPoint(i: Integer; N: Integer): TPoint;

implementation

function PointToPolicy(p: TPoint; N: Integer): Integer;
begin
  if p < 0 then Exit(N * N);
  Result := ((p div (N + 2)) - 1) * N + ((p mod (N + 2)) - 1);
end;

function PolicyToPoint(i: Integer; N: Integer): TPoint;
begin
  if i >= N * N then Exit(PassMove);
  Result := (i div N + 1) * (N + 2) + (i mod N + 1);
end;

{ ---------------- 构造 ---------------- }

constructor TGoNet.Create(const cfg: TNetConfig);
var
  need, off, i: Integer;
  fanIn, fanOut: Integer;
begin
  FCfg := cfg;
  FN := cfg.Size;
  FCh := cfg.Ch;
  FBlocks := cfg.Blocks;
  FFeat := NumFeat;
  FPolicySize := FN * FN + 1;

  off := 0;
  FOffConv1W := off; Inc(off, FCh * FFeat * 9);
  FOffConv1B := off; Inc(off, FCh);
  SetLength(FOffBlockW, FBlocks);
  SetLength(FOffBlockB, FBlocks);
  SetLength(FOffBlockW2, FBlocks);
  SetLength(FOffBlockB2, FBlocks);
  for i := 0 to FBlocks - 1 do
  begin
    FOffBlockW[i] := off; Inc(off, FCh * FCh * 9);
    FOffBlockB[i] := off; Inc(off, FCh);
    FOffBlockW2[i] := off; Inc(off, FCh * FCh * 9);
    FOffBlockB2[i] := off; Inc(off, FCh);
  end;
  FOffPolW := off; Inc(off, 2 * FCh);
  FOffPolB := off; Inc(off, 2);
  FOffPolFW := off; Inc(off, FPolicySize * (2 * FN * FN));
  FOffPolFB := off; Inc(off, FPolicySize);
  FOffValW := off; Inc(off, FCh);
  FOffValB := off; Inc(off, 1);
  FOffValFW := off; Inc(off, cfg.ValueHidden * (FN * FN));
  FOffValFB := off; Inc(off, cfg.ValueHidden);
  FOffVal2W := off; Inc(off, cfg.ValueHidden);
  FOffVal2B := off; Inc(off, 1);
  need := off;

  SetLength(FW, need);
  SetLength(FG, need);
  SetLength(FM, need);
  SetLength(FV, need);
  SetLength(FC1, FCh * FN * FN);
  SetLength(FBlockIn, FBlocks);
  SetLength(FBlockMid, FBlocks);
  SetLength(FBlockOut, FBlocks);
  for i := 0 to FBlocks - 1 do
  begin
    SetLength(FBlockIn[i], FCh * FN * FN);
    SetLength(FBlockMid[i], FCh * FN * FN);
    SetLength(FBlockOut[i], FCh * FN * FN);
  end;
  SetLength(FPolConv, 2 * FN * FN);
  SetLength(FPolLogit, FPolicySize);
  SetLength(FLastPolicy, FPolicySize);
  SetLength(FValConv, FN * FN);
  SetLength(FValH, cfg.ValueHidden);
  FAdamT := 0;
end;

class function TGoNet.DefaultConfig(ASize: Integer): TNetConfig;
begin
  Result.Size := ASize;
  Result.Ch := 16;
  Result.Blocks := 2;
  Result.ValueHidden := 64;
end;

function TGoNet.LayerCount: Integer;
begin
  Result := Length(FW);
end;

function TGoNet.IdxConv1W(oc, ic, k: Integer): Integer;
begin
  Result := FOffConv1W + (oc * FFeat + ic) * 9 + k;
end;

procedure TGoNet.RandomInit(rnd: TRand);
var
  i, k, n: Integer;
  scale: Double;
begin
  // He 初始化: N(0, sqrt(2/fanIn))
  k := 0;
  scale := Sqrt(2.0 / (FFeat * 9));
  for i := 0 to FCh * FFeat * 9 - 1 do
    FW[FOffConv1W + i] := Single(rnd.NextGauss * scale);
  for i := 0 to FCh - 1 do
    FW[FOffConv1B + i] := 0;
  for k := 0 to FBlocks - 1 do
  begin
    scale := Sqrt(2.0 / (FCh * 9));
    for i := 0 to FCh * FCh * 9 - 1 do
    begin
      FW[FOffBlockW[k] + i] := Single(rnd.NextGauss * scale);
      FW[FOffBlockW2[k] + i] := Single(rnd.NextGauss * scale);
    end;
    for i := 0 to FCh - 1 do
    begin
      FW[FOffBlockB[k] + i] := 0;
      FW[FOffBlockB2[k] + i] := 0;
    end;
  end;
  scale := Sqrt(2.0 / FCh);
  for i := 0 to 2 * FCh - 1 do FW[FOffPolW + i] := Single(rnd.NextGauss * scale);
  FW[FOffPolB] := 0; FW[FOffPolB + 1] := 0;
  scale := Sqrt(2.0 / (2 * FN * FN));
  for i := 0 to FPolicySize * (2 * FN * FN) - 1 do
    FW[FOffPolFW + i] := Single(rnd.NextGauss * scale * 0.1);
  for i := 0 to FPolicySize - 1 do FW[FOffPolFB + i] := 0;
  scale := Sqrt(2.0 / FCh);
  for i := 0 to FCh - 1 do FW[FOffValW + i] := Single(rnd.NextGauss * scale);
  FW[FOffValB] := 0;
  scale := Sqrt(2.0 / (FN * FN));
  for i := 0 to FCfg.ValueHidden * (FN * FN) - 1 do
    FW[FOffValFW + i] := Single(rnd.NextGauss * scale);
  for i := 0 to FCfg.ValueHidden - 1 do FW[FOffValFB + i] := 0;
  scale := Sqrt(2.0 / FCfg.ValueHidden);
  for i := 0 to FCfg.ValueHidden - 1 do FW[FOffVal2W + i] := Single(rnd.NextGauss * scale);
  FW[FOffVal2B] := 0;
  FillChar(FG[0], Length(FG) * SizeOf(Single), 0);
  FillChar(FM[0], Length(FM) * SizeOf(Single), 0);
  FillChar(FV[0], Length(FV) * SizeOf(Single), 0);
  FAdamT := 0;
end;

{ ---------------- 特征 ---------------- }

{ 规范视角: 平面 0 永远是"行棋方自己的子", 网络对黑白完全对称 }
procedure TGoNet.ExtractFeatures(b: TBoard; var feat: TSingleArr);
var
  p, i, n, lastIdx, koIdx: Integer;
  c: Byte;
  me, opp: Byte;
begin
  n := FN * FN;
  if Length(feat) <> FFeat * n then SetLength(feat, FFeat * n);
  FillChar(feat[0], FFeat * n * SizeOf(Single), 0);
  me := b.ToMove;
  if me = BBlack then opp := BWhite else opp := BBlack;
  lastIdx := -1;
  koIdx := -1;
  for i := 0 to b.PointCount - 1 do
  begin
    p := b.PointAt(i);
    c := b.StoneAt(p);
    if c = me then feat[0 * n + i] := 1
    else if c = opp then feat[1 * n + i] := 1
    else feat[2 * n + i] := 1;
    if p = b.LastMove then lastIdx := i;
    if p = b.Ko then koIdx := i;
  end;
  if lastIdx >= 0 then feat[3 * n + lastIdx] := 1;
  if koIdx >= 0 then feat[4 * n + koIdx] := 1;
end;

{ ---------------- 前向 ---------------- }

procedure Conv3Forward(const src: TSingleArr; inC: Integer; dst: TSingleArr;
  outC: Integer; const W: TSingleArr; wOff: Integer; const B: TSingleArr;
  bOff: Integer; N: Integer; relu: Boolean);
var
  oc, ic, y, x, ky, kx, iy, ix, pIn, pW, base: Integer;
  s: Single;
begin
  for oc := 0 to outC - 1 do
  begin
    base := oc * N * N;
    for y := 0 to N - 1 do
      for x := 0 to N - 1 do
      begin
        s := B[bOff + oc];
        for ic := 0 to inC - 1 do
        begin
          pIn := ic * N * N;
          pW := wOff + (oc * inC + ic) * 9;
          for ky := -1 to 1 do
          begin
            iy := y + ky;
            if (iy < 0) or (iy >= N) then Continue;
            for kx := -1 to 1 do
            begin
              ix := x + kx;
              if (ix < 0) or (ix >= N) then Continue;
              s := s + src[pIn + iy * N + ix] * W[pW + (ky + 1) * 3 + (kx + 1)];
            end;
          end;
        end;
        if relu and (s < 0) then s := 0;
        dst[base + y * N + x] := s;
      end;
  end;
end;

procedure Conv1Forward(const src: TSingleArr; inC: Integer; dst: TSingleArr;
  outC: Integer; const W: TSingleArr; wOff: Integer; const B: TSingleArr;
  bOff: Integer; N: Integer; relu: Boolean);
var
  oc, ic, i: Integer;
  s: Single;
begin
  for oc := 0 to outC - 1 do
  begin
    for i := 0 to N * N - 1 do
    begin
      s := B[bOff + oc];
      for ic := 0 to inC - 1 do
        s := s + src[ic * N * N + i] * W[wOff + oc * inC + ic];
      if relu and (s < 0) then s := 0;
      dst[oc * N * N + i] := s;
    end;
  end;
end;

function SoftmaxInPlace(var a: TSingleArr; n: Integer): Double;
var
  i: Integer;
  mx, sum: Double;
begin
  mx := a[0];
  for i := 1 to n - 1 do
    if a[i] > mx then mx := a[i];
  sum := 0;
  for i := 0 to n - 1 do
  begin
    a[i] := Exp(a[i] - mx);
    sum := sum + a[i];
  end;
  if sum <= 0 then sum := 1;
  for i := 0 to n - 1 do a[i] := a[i] / sum;
  Result := sum;
end;

function TGoNet.Forward(const feat: TSingleArr): Double;
var
  i, k, n: Integer;
  h: TSingleArr;
  s: Single;
  vsum: Double;
begin
  n := FN * FN;
  FFeatBuf := Copy(feat);
  Conv3Forward(feat, FFeat, FC1, FCh, FW, FOffConv1W, FW, FOffConv1B, FN, True);
  for k := 0 to FBlocks - 1 do
  begin
    if k = 0 then
      Conv3Forward(FC1, FCh, FBlockMid[0], FCh, FW, FOffBlockW[0], FW, FOffBlockB[0], FN, True)
    else
      Conv3Forward(FBlockOut[k - 1], FCh, FBlockMid[k], FCh, FW, FOffBlockW[k], FW, FOffBlockB[k], FN, True);
    Conv3Forward(FBlockMid[k], FCh, FBlockOut[k], FCh, FW, FOffBlockW2[k], FW, FOffBlockB2[k], FN, False);
    // 残差 + ReLU
    if k = 0 then
      for i := 0 to FCh * n - 1 do
      begin
        FBlockOut[k][i] := FBlockOut[k][i] + FC1[i];
        if FBlockOut[k][i] < 0 then FBlockOut[k][i] := 0;
      end
    else
      for i := 0 to FCh * n - 1 do
      begin
        FBlockOut[k][i] := FBlockOut[k][i] + FBlockOut[k - 1][i];
        if FBlockOut[k][i] < 0 then FBlockOut[k][i] := 0;
      end;
  end;
  if FBlocks = 0 then
    Conv1Forward(FC1, FCh, FPolConv, 2, FW, FOffPolW, FW, FOffPolB, FN, True)
  else
    Conv1Forward(FBlockOut[FBlocks - 1], FCh, FPolConv, 2, FW, FOffPolW, FW, FOffPolB, FN, True);
  // 策略全连接
  for i := 0 to FPolicySize - 1 do
  begin
    s := FW[FOffPolFB + i];
    for k := 0 to 2 * n - 1 do
      s := s + FPolConv[k] * FW[FOffPolFW + i * (2 * n) + k];
    FPolLogit[i] := s;
  end;
  SoftmaxInPlace(FPolLogit, FPolicySize);
  for i := 0 to FPolicySize - 1 do FLastPolicy[i] := FPolLogit[i];
  // 价值头
  if FBlocks = 0 then
    Conv1Forward(FC1, FCh, FValConv, 1, FW, FOffValW, FW, FOffValB, FN, True)
  else
    Conv1Forward(FBlockOut[FBlocks - 1], FCh, FValConv, 1, FW, FOffValW, FW, FOffValB, FN, True);
  for i := 0 to FCfg.ValueHidden - 1 do
  begin
    s := FW[FOffValFB + i];
    for k := 0 to n - 1 do
      s := s + FValConv[k] * FW[FOffValFW + i * n + k];
    if s < 0 then s := 0;
    FValH[i] := s;
  end;
  vsum := 0;
  for i := 0 to FCfg.ValueHidden - 1 do
    vsum := vsum + FValH[i] * FW[FOffVal2W + i];
  vsum := vsum + FW[FOffVal2B];
  FLastValue := Tanh(vsum);
  Result := FLastValue;
end;

function TGoNet.PolicyAt(i: Integer): Double;
begin
  Result := FLastPolicy[i];
end;

function TGoNet.PolicyArr: TSingleArr;
begin
  Result := Copy(FLastPolicy);
end;

{ ---------------- 反向 ---------------- }

procedure TGoNet.ZeroGrad;
begin
  FillChar(FG[0], Length(FG) * SizeOf(Single), 0);
end;

procedure Conv3Backward(const src, dOut: TSingleArr; inC, outC: Integer;
  dSrc: TSingleArr; const W, dW: TSingleArr; wOff: Integer; dB: TSingleArr;
  bOff: Integer; N: Integer; relu: Boolean; const act: TSingleArr);
{ 累加 dSrc(若非 nil) 与 dW/dB; act 为 relu 后的输出, 用于屏蔽被截断的位置 }
var
  oc, ic, y, x, ky, kx, iy, ix, pIn, pW, base: Integer;
  g: Single;
begin
  for oc := 0 to outC - 1 do
  begin
    base := oc * N * N;
    for y := 0 to N - 1 do
      for x := 0 to N - 1 do
      begin
        g := dOut[base + y * N + x];
        if g = 0 then Continue;
        if relu and (act[base + y * N + x] <= 0) then Continue;
        for ic := 0 to inC - 1 do
        begin
          pIn := ic * N * N;
          pW := wOff + (oc * inC + ic) * 9;
          for ky := -1 to 1 do
          begin
            iy := y + ky;
            if (iy < 0) or (iy >= N) then Continue;
            for kx := -1 to 1 do
            begin
              ix := x + kx;
              if (ix < 0) or (ix >= N) then Continue;
              dW[pW + (ky + 1) * 3 + (kx + 1)] := dW[pW + (ky + 1) * 3 + (kx + 1)]
                + g * src[pIn + iy * N + ix];
              if dSrc <> nil then
                dSrc[pIn + iy * N + ix] := dSrc[pIn + iy * N + ix]
                  + g * W[pW + (ky + 1) * 3 + (kx + 1)];
            end;
          end;
        end;
        if dB <> nil then
          dB[bOff + oc] := dB[bOff + oc] + g;
      end;
  end;
end;

procedure Conv1Backward(const src, dOut: TSingleArr; inC, outC: Integer;
  dSrc: TSingleArr; const W, dW: TSingleArr; wOff: Integer; dB: TSingleArr;
  bOff: Integer; N: Integer; relu: Boolean; const act: TSingleArr);
var
  oc, ic, i, base: Integer;
  g: Single;
begin
  for oc := 0 to outC - 1 do
  begin
    base := oc * N * N;
    for i := 0 to N * N - 1 do
    begin
      g := dOut[base + i];
      if g = 0 then Continue;
      if relu and (act[base + i] <= 0) then Continue;
      for ic := 0 to inC - 1 do
      begin
        dW[wOff + oc * inC + ic] := dW[wOff + oc * inC + ic] + g * src[ic * N * N + i];
        if dSrc <> nil then
          dSrc[ic * N * N + i] := dSrc[ic * N * N + i] + g * W[wOff + oc * inC + ic];
      end;
      if dB <> nil then
        dB[bOff + oc] := dB[bOff + oc] + g;
    end;
  end;
end;

procedure TGoNet.Backward(const pi: TSingleArr; vTarget: Double);
var
  dTop, dIn, dMid, dPol, dValConv, dValH, dLogit: TSingleArr;
  i, k, n, vh: Integer;
  g: Double;
  top: TSingleArr;
begin
  n := FN * FN;
  vh := FCfg.ValueHidden;
  SetLength(dTop, FCh * n);
  SetLength(dIn, FCh * n);
  SetLength(dMid, FCh * n);
  SetLength(dPol, 2 * n);
  SetLength(dValConv, n);
  SetLength(dValH, vh);
  SetLength(dLogit, FPolicySize);
  FillChar(dTop[0], FCh * n * SizeOf(Single), 0);
  FillChar(dPol[0], 2 * n * SizeOf(Single), 0);
  FillChar(dValConv[0], n * SizeOf(Single), 0);

  // ---- 策略损失: 交叉熵, dL/dlogit = p - pi ----
  for i := 0 to FPolicySize - 1 do
    dLogit[i] := FPolLogit[i] - pi[i];
  for i := 0 to FPolicySize - 1 do
  begin
    g := dLogit[i];
    if g = 0 then Continue;
    FG[FOffPolFB + i] := FG[FOffPolFB + i] + Single(g);
    for k := 0 to 2 * n - 1 do
    begin
      FG[FOffPolFW + i * (2 * n) + k] := FG[FOffPolFW + i * (2 * n) + k] + Single(g * FPolConv[k]);
      dPol[k] := dPol[k] + Single(g * FW[FOffPolFW + i * (2 * n) + k]);
    end;
  end;
  if FBlocks = 0 then
    Conv1Backward(FC1, dPol, FCh, 2, dTop, FW, FG, FOffPolW, FG, FOffPolB, FN, True, FPolConv)
  else
    Conv1Backward(FBlockOut[FBlocks - 1], dPol, FCh, 2, dTop, FW, FG, FOffPolW, FG, FOffPolB, FN, True, FPolConv);

  // ---- 价值损失: 0.5*(v-target)^2, v = tanh(z) ----
  g := (FLastValue - vTarget) * (1 - FLastValue * FLastValue);
  FG[FOffVal2B] := FG[FOffVal2B] + Single(g);
  for i := 0 to vh - 1 do
  begin
    FG[FOffVal2W + i] := FG[FOffVal2W + i] + Single(g * FValH[i]);
    dValH[i] := Single(g * FW[FOffVal2W + i]);
  end;
  for i := 0 to vh - 1 do
  begin
    if FValH[i] <= 0 then dValH[i] := 0;
    g := dValH[i];
    if g = 0 then Continue;
    FG[FOffValFB + i] := FG[FOffValFB + i] + Single(g);
    for k := 0 to n - 1 do
    begin
      FG[FOffValFW + i * n + k] := FG[FOffValFW + i * n + k] + Single(g * FValConv[k]);
      dValConv[k] := dValConv[k] + Single(g * FW[FOffValFW + i * n + k]);
    end;
  end;
  if FBlocks = 0 then
    Conv1Backward(FC1, dValConv, FCh, 1, dTop, FW, FG, FOffValW, FG, FOffValB, FN, True, FValConv)
  else
    Conv1Backward(FBlockOut[FBlocks - 1], dValConv, FCh, 1, dTop, FW, FG, FOffValW, FG, FOffValB, FN, True, FValConv);

  // ---- 残差块反向 ----
  for k := FBlocks - 1 downto 0 do
  begin
    // o_k = relu(z + in), 其中 z = convB(mid)
    for i := 0 to FCh * n - 1 do
      if FBlockOut[k][i] <= 0 then dTop[i] := 0;
    // 直连梯度: dIn = dTop, 同时 z 的梯度也是 dTop
    for i := 0 to FCh * n - 1 do dIn[i] := dTop[i];
    // convB (无 relu)
    FillChar(dMid[0], FCh * n * SizeOf(Single), 0);
    Conv3Backward(FBlockMid[k], dTop, FCh, FCh, dMid, FW, FG, FOffBlockW2[k],
      FG, FOffBlockB2[k], FN, False, FBlockOut[k]);
    // mid = relu(convA(in))
    for i := 0 to FCh * n - 1 do
      if FBlockMid[k][i] <= 0 then dMid[i] := 0;
    if k = 0 then
      Conv3Backward(FC1, dMid, FCh, FCh, dIn, FW, FG, FOffBlockW[k], FG, FOffBlockB[k], FN, False, FBlockMid[k])
    else
      Conv3Backward(FBlockOut[k - 1], dMid, FCh, FCh, dIn, FW, FG, FOffBlockW[k],
        FG, FOffBlockB[k], FN, False, FBlockMid[k]);
    // 继续向下传递
    for i := 0 to FCh * n - 1 do dTop[i] := dIn[i];
  end;
  // ---- conv1 反向 (输入是特征) ----
  for i := 0 to FCh * n - 1 do
    if FC1[i] <= 0 then dTop[i] := 0;
  Conv3Backward(FFeatBuf, dTop, FFeat, FCh, nil, FW, FG, FOffConv1W, FG, FOffConv1B, FN, False, FC1);
end;

procedure TGoNet.AdamInit;
begin
  FAdamT := 0;
end;

procedure TGoNet.ApplyAdam(lr: Double; nSamples: Integer);
const
  beta1 = 0.9;
  beta2 = 0.999;
  eps = 1E-8;
var
  i: Integer;
  g, m, v: Double;
  scale: Double;
begin
  if nSamples <= 0 then nSamples := 1;
  Inc(FAdamT);
  scale := lr / nSamples;
  for i := 0 to Length(FW) - 1 do
  begin
    g := FG[i] * scale;
    if g = 0 then Continue;
    m := beta1 * FM[i] + (1 - beta1) * g;
    v := beta2 * FV[i] + (1 - beta2) * g * g;
    FM[i] := m;
    FV[i] := v;
    g := (m / (1 - Power(beta1, FAdamT))) / (Sqrt(v / (1 - Power(beta2, FAdamT))) + eps);
    FW[i] := FW[i] - g;
  end;
end;

function TGoNet.GetWeight(i: Integer): Single;
begin
  Result := FW[i];
end;

procedure TGoNet.SetWeight(i: Integer; v: Single);
begin
  FW[i] := v;
end;

function TGoNet.GradAt(i: Integer): Single;
begin
  Result := FG[i];
end;

{ ---------------- 存取 ---------------- }

procedure TGoNet.SaveToFile(const aFile: string);
var
  f: TFileStream;
  h: array[0..5] of Integer;
begin
  f := TFileStream.Create(aFile, fmCreate);
  try
    h[0] := NetMagic; h[1] := NetVersion;
    h[2] := FN; h[3] := FCh; h[4] := FBlocks; h[5] := FCfg.ValueHidden;
    f.Write(h[0], SizeOf(h));
    f.Write(FW[0], Length(FW) * SizeOf(Single));
  finally
    f.Free;
  end;
end;

procedure TGoNet.LoadFromFile(const aFile: string);
var
  f: TFileStream;
  h: array[0..5] of Integer;
begin
  f := TFileStream.Create(aFile, fmOpenRead);
  try
    f.Read(h[0], SizeOf(h));
    if (h[0] <> NetMagic) or (h[1] <> NetVersion) then
      raise Exception.Create('权重文件格式不符');
    if (h[2] <> FN) or (h[3] <> FCh) or (h[4] <> FBlocks) or (h[5] <> FCfg.ValueHidden) then
      raise Exception.Create('权重文件与网络配置不符');
    f.Read(FW[0], Length(FW) * SizeOf(Single));
  finally
    f.Free;
  end;
end;

end.
