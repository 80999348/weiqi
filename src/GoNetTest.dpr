program GoNetTest;
{$APPTYPE CONSOLE}
{ 数值梯度校验: 用有限差分验证反向传播 }
uses SysUtils, Math, GoCore, GoUtil, GoNet;

var
  net: TGoNet;
  cfg: TNetConfig;
  b: TBoard;
  feat, pi: TSingleArr;
  rnd: TRand;
  i, k, bs: Integer;
  vt, eps, analytic, numeric, l0, lp, lm, err: Double;
  maxErr, avgErr: Double;
  seq: array[0..11] of string;
  cs1, cs2, cs3: Double;

function Loss: Double;
var
  j: Integer;
  v: Double;
begin
  v := net.Forward(feat);
  Result := 0.5 * (v - vt) * (v - vt);
  for j := 0 to High(pi) do
    if pi[j] > 0 then
      Result := Result - pi[j] * Ln(Max(1E-9, net.PolicyAt(j)));
end;

begin
  cfg := TGoNet.DefaultConfig(9);
  cfg.Ch := 4;
  cfg.Blocks := 1;
  cfg.ValueHidden := 16;
  net := TGoNet.Create(cfg);
  rnd := TRand.Create(12345);
  net.RandomInit(rnd);
  bs := cfg.Size;
  b := TBoard.Create(bs, 6.5);
  seq[0] := 'E5'; seq[1] := 'F6'; seq[2] := 'D4'; seq[3] := 'C5';
  seq[4] := 'G5'; seq[5] := 'E7'; seq[6] := 'D7'; seq[7] := 'F4';
  seq[8] := 'C3'; seq[9] := 'G7'; seq[10] := 'E3'; seq[11] := 'D6';
  for i := 0 to 11 do b.Play(b.StrToCoord(seq[i]));
  net.ExtractFeatures(b, feat);
  // 目标: 某个策略分布 + 价值
  SetLength(pi, bs * bs + 1);
  for i := 0 to High(pi) do pi[i] := 0;
  pi[PointToPolicy(b.Pt(3, 3), bs)] := 0.5;
  pi[PointToPolicy(b.Pt(5, 5), bs)] := 0.3;
  pi[bs * bs] := 0.2;
  vt := 0.7;
  cs1 := 0; cs2 := 0; cs3 := 0;
  if ParamStr(1) = 'valonly' then
  begin
    net.Forward(feat);
    pi := net.PolicyArr;   // 策略目标 = 当前输出 -> 策略梯度为 0
  end
  else if ParamStr(1) = 'polonly' then
  begin
    vt := net.Forward(feat);  // 价值目标 = 当前输出 -> 价值梯度为 0
  end;
  // 先训练若干步, 让 ReLU 单元活起来, 否则梯度全为 0, 校验没有意义
  for i := 1 to 40 do
  begin
    net.ZeroGrad;
    net.Forward(feat);
    net.Backward(pi, vt);
    net.ApplyAdam(0.02, 1);
  end;
  net.ZeroGrad;
  net.Forward(feat);
  net.Backward(pi, vt);
  eps := 1E-2;
  maxErr := 0;
  avgErr := 0;
  k := 0;
  for i := 0 to net.NumWeights - 1 do
  begin
    l0 := net.GetWeight(i);
    net.SetWeight(i, l0 + eps);
    lp := Loss;
    net.SetWeight(i, l0 - eps);
    lm := Loss;
    net.SetWeight(i, l0);
    analytic := net.GradAt(i);
    numeric := (lp - lm) / (2 * eps);
    if Abs(analytic) + Abs(numeric) > 1E-5 then
    begin
      err := Abs(analytic - numeric) / (Abs(numeric) + 1E-6);
      if err > maxErr then maxErr := err;
      avgErr := avgErr + err;
      Inc(k);
    end;
    cs1 := cs1 + analytic * numeric;
    cs2 := cs2 + analytic * analytic;
    cs3 := cs3 + numeric * numeric;
  end;
  avgErr := avgErr / Max(1, k);
  Writeln(Format('比较 %d 个有效权重, 平均相对误差 %.2e, 最大 %.2e', [k, avgErr, maxErr]));
  Writeln(Format('梯度余弦相似度 %.6f', [cs1 / Sqrt(cs2 * cs3)]));
  if maxErr < 1E-2 then Writeln('梯度校验通过')
  else Writeln('梯度校验失败');
end.
