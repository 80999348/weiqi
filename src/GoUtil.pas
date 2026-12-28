unit GoUtil;
{ 公共工具: 快速随机数发生器、计时器 }
{$IFDEF FPC}{$MODE DELPHI}{$ENDIF}
{$R-}{$Q-}{$H+}

interface

uses
  SysUtils, Math;

type
  { xorshift64* 随机数发生器: 比 System.Random 快，状态独立，适合多线程 }
  TRand = class
  private
    FS: UInt64;
  public
    constructor Create(aSeed: Integer = 0);
    procedure SetSeed(aSeed: Integer);
    function NextU64: UInt64;
    function Next(max: Integer): Integer;          // [0, max)
    function NextDouble: Double;                   // [0, 1)
    function Range(a, b: Integer): Integer;        // [a, b]
    procedure ShuffleInt(var a: array of Integer; n: Integer);
    function NextGauss: Double;                    // 标准正态 (Box-Muller)
  end;

  TStopwatch = record
  private
    FT0: Double;
  public
    procedure Start;
    function ElapsedMs: Double;
    function ElapsedSec: Double;
  end;

function NowSec: Double;

implementation

constructor TRand.Create(aSeed: Integer);
begin
  inherited Create;
  SetSeed(aSeed);
end;

procedure TRand.SetSeed(aSeed: Integer);
begin
  FS := UInt64(Cardinal(aSeed)) * UInt64(6364136223846793005) + UInt64(1442695040888963407);
  if FS = 0 then FS := UInt64(88172645463325252);
  NextU64;
end;

function TRand.NextU64: UInt64;
begin
  FS := FS xor (FS shr 12);
  FS := FS xor (FS shl 25);
  FS := FS xor (FS shr 27);
  Result := FS * UInt64(2685821657736338717);
end;

function TRand.Next(max: Integer): Integer;
begin
  if max <= 1 then Exit(0);
  Result := Integer((NextU64 shr 33) mod UInt64(max));
end;

function TRand.Range(a, b: Integer): Integer;
begin
  if b <= a then Exit(a);
  Result := a + Next(b - a + 1);
end;

function TRand.NextDouble: Double;
begin
  Result := (NextU64 shr 11) * (1.0 / 9007199254740992.0);
end;

function TRand.NextGauss: Double;
var
  u, v: Double;
begin
  u := NextDouble;
  v := NextDouble;
  if u < 1E-12 then u := 1E-12;
  Result := Sqrt(-2 * Ln(u)) * Cos(2 * Pi * v);
end;

procedure TRand.ShuffleInt(var a: array of Integer; n: Integer);
var
  i, j, t: Integer;
begin
  for i := n - 1 downto 1 do
  begin
    j := Next(i + 1);
    t := a[i]; a[i] := a[j]; a[j] := t;
  end;
end;

procedure TStopwatch.Start;
begin
  FT0 := Now;
end;

function TStopwatch.ElapsedMs: Double;
begin
  Result := (Now - FT0) * 86400000.0;
end;

function TStopwatch.ElapsedSec: Double;
begin
  Result := (Now - FT0) * 86400.0;
end;

function NowSec: Double;
begin
  Result := Now * 86400.0;
end;

end.
