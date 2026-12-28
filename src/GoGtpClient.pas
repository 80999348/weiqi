unit GoGtpClient;
{ 用管道驱动外部 GTP 引擎（如 Pachi / GNU Go / KataGo），供界面调用 }

interface

uses SysUtils, Classes, Windows;

type
  TGtpEngine = class;

  TGtpReader = class(TThread)
  private
    FOwner: TGtpEngine;
    FH: THandle;
  protected
    procedure Execute; override;
  public
    constructor Create(AOwner: TGtpEngine; AH: THandle);
  end;

  TGtpEngine = class
  private
    FhWrite, FhRead, FhNull: THandle;
    FProc: THandle;
    FReader: TGtpReader;
    FLines: TStringList;
    FLock: TRTLCriticalSection;
    FExe: string;
    FArgs: string;
    FDead: Boolean;
    FLastErr: Boolean;
    FLog: string;
  public
    constructor Create(const aExe: string; const aArgs: string = '');
    destructor Destroy; override;
    procedure PushLine(const s: string);
    procedure MarkDead;
    function  Send(const Cmd: string; TimeoutMs: Integer = 60000): string;
    // 额外终止行(例如 KataGo 的 "play ..."), 收集到的整段文本原样返回
    function  SendEx(const Cmd: string; TimeoutMs: Integer; const ExtraTerm: string;
      SkipEmptyAck: Boolean = False): string;
    // KataGo 专用: kata-genmove_analyze, 返回着法, WinRate 为行棋方胜率(失败 -1)
    function  Analyze(const c: string; TimeoutMs: Integer; out WinRate: Double): string;
    function  Cmd(const c: string; TimeoutMs: Integer = 60000): string;  // 去掉 '= ' 前缀
    function  Alive: Boolean;
    property Dead: Boolean read FDead;
    property LastError: Boolean read FLastErr;   // 上一条命令是否被引擎拒绝
    property Exe: string read FExe;
    property Log: string read FLog;
  end;

// 在程序目录下依次查找外部引擎, 找不到返回空串
function FindExternalEngine: string;

// KataGo 的查找结果(含本机显卡检测)
type
  TKataGoInfo = record
    Exe: string;        // 选中的可执行文件(完整路径)
    Model: string;      // 网络文件名(相对 pachi 目录)
    Cfg: string;        // 配置文件(相对 pachi 目录), 没有则为空
    IsGPU: Boolean;     // True = 选中的是 GPU 版引擎
    GPUName: string;    // 本机检测到的独立显卡名, 没有则为空
    HasNVidia: Boolean; // 是否有 NVIDIA 驱动
    GPUNote: string;    // GPU 版跑不起来时的说明(回退 CPU 的原因)
    NetNote: string;    // 网络自动选择时的说明(如: b18c384nbt 太大已跳过)
    NetClass: Integer;  // 本机 GPU 能力等级 0=无/核显 1=老独显 2=现代独显
  end;

  TKataModelArr = array of string;   // 网络文件名列表
  TKataSizeArr = array of Int64;     // 对应体积(字节)

// 找 KataGo: 有 GPU 版引擎且检测到 NVIDIA 显卡时优先用 GPU 版。
// NetSel='' 表示自动: 按本机 GPU 性能挑能带动的最大网络; 否则用用户指定的网络文件名。
// DoProbe=False 时跳过 GPU 试跑(启动时用, 避免卡住界面)。
function FindKataGoEx(out Info: TKataGoInfo; DoProbe: Boolean = True;
  const NetSel: string = ''): Boolean;
// 把 g170e-b10c128-xxx.bin.gz 缩成 b10c128
function ShortNetName(const fn: string): string;
// 列出 pachi 目录下所有网络, 按体积从大到小
function ListKataGoModels(out Models: TKataModelArr; out Sizes: TKataSizeArr): Integer;
// 兼容旧调用: 只返回 exe / 网络 / 配置
function FindKataGo(out aExe, aModel, aCfg: string): Boolean;

implementation

function FindExternalEngine: string;
const
  NAMES: array[0..5] of string = (
    'pachi\pachi.exe', 'engines\pachi.exe', 'pachi.exe',
    'gnugo\gnugo.exe', 'engines\gnugo.exe', 'gnugo.exe');
var
  i: Integer;
  d: string;
begin
  Result := '';
  d := ExtractFilePath(ParamStr(0));
  for i := 0 to High(NAMES) do
  begin
    if FileExists(d + NAMES[i]) then Exit(d + NAMES[i]);
    if FileExists(d + '..\' + NAMES[i]) then Exit(ExpandFileName(d + '..\' + NAMES[i]));
  end;
end;

{ ---------------- 本机显卡检测 ---------------- }

type
  TDisplayDeviceRec = record
    cb: DWORD;
    DeviceName: array[0..31] of Char;
    DeviceString: array[0..127] of Char;
    StateFlags: DWORD;
    DeviceID: array[0..127] of Char;
    DeviceKey: array[0..127] of Char;
  end;

function EnumDisplayDevicesW(Unused: Pointer; DevNum: DWORD;
  var lpDisplayDevice: TDisplayDeviceRec; dwFlags: DWORD): BOOL; stdcall;
  external 'user32.dll' name 'EnumDisplayDevicesW';

// 本机独立显卡的名字(NVIDIA / AMD), 没有返回空串
function DetectGPUName: string;
var
  dd: TDisplayDeviceRec;
  i: DWORD;
  s, u: string;
begin
  Result := '';
  i := 0;
  while True do
  begin
    // 每次调用前清空并填 cb, 否则 EnumDisplayDevices 会写越界(踩栈);
    // 注意不能放在循环体里读完再清, 会把刚取到的名字抹掉。
    FillChar(dd, SizeOf(dd), 0);
    dd.cb := SizeOf(dd);
    if not EnumDisplayDevicesW(nil, i, dd, 0) then Break;
    s := PChar(@dd.DeviceString[0]);
    u := UpperCase(s);
    if (s <> '') and ((Pos('NVIDIA', u) > 0) or (Pos('AMD', u) > 0) or
      (Pos('RADEON', u) > 0)) then
    begin
      Result := s;
      Break;
    end;
    Inc(i);
  end;
end;

// NVIDIA 驱动里带 CUDA 运行库才算能跑 CUDA 版
function HasNvidiaDriver: Boolean;
var
  buf: array[0..MAX_PATH] of Char;
  n: UINT;
begin
  Result := False;
  n := GetSystemDirectory(buf, MAX_PATH);
  if n > 0 then
    Result := FileExists(Copy(buf, 0, n) + '\nvcuda.dll');
end;

const
  KATA_GPU_EXES: array[0..3] of string =
    ('katago_trt.exe', 'katago_cuda.exe', 'katago_gpu.exe', 'katago_opencl.exe');

var
  // 探针结果缓存: 同一个 exe 只试一次(OpenCL 首次要调参, 可能几十秒)
  GProbeKey: string = '';   // exe|model, 试跑缓存键
  GProbeOK: Boolean = False;

// 试跑一次: 起引擎 + 9 路 2 秒搜一手, 能正常走出棋来才算可用。
// GPU 版在显卡不支持/驱动太老时会卡死或报错, 必须试过才敢用。
function ProbeKataGo(const aExe, aCfg, aModel: string; TimeoutMs: Integer): Boolean;
var
  e: TGtpEngine;
  r: string;
begin
  Result := False;
  try
    // GPU(OpenCL) 后端不吃 time_settings, 必须用 maxTime 限时, 否则会一直搜下去
    e := TGtpEngine.Create(aExe, Format('gtp -config %s -model %s -override-config ' +
      'logToStderr=true,logAllGTPCommunication=false,numSearchThreads=8,' +
      'maxVisits=1000000,maxPlayouts=1000000,maxTime=2.0', [aCfg, aModel]));
  except
    Exit(False);
  end;
  try
    r := e.Cmd('version', TimeoutMs);
    if (r <> '') and (not e.Dead) then
    begin
      e.Cmd('boardsize 9', TimeoutMs);
      e.Cmd('time_settings 0 2 1', TimeoutMs);
      r := e.Cmd('genmove b', TimeoutMs);
      Result := (r <> '') and (not e.Dead);
    end;
  finally
    e.Free;
  end;
end;

// pachi 目录定位: 程序目录下, 或上一级目录下; 找不到返回空串
function KataDir: string;
  function HasKata(base: string): Boolean;
  var
    j: Integer;
  begin
    Result := FileExists(base + 'pachi\katago_cpu.exe');
    if not Result then
      for j := 0 to High(KATA_GPU_EXES) do
        if FileExists(base + 'pachi\' + KATA_GPU_EXES[j]) then Exit(True);
  end;
var
  d: string;
begin
  d := ExtractFilePath(ParamStr(0));
  if HasKata(d) then Exit(d);
  if HasKata(d + '..\') then Exit(ExpandFileName(d + '..\'));
  Result := '';
end;

function ShortNetName(const fn: string): string;
var
  i, j, k: Integer;
begin
  Result := fn;
  i := 1;
  while i <= Length(fn) do
  begin
    if (fn[i] = 'b') and (i + 1 <= Length(fn)) and (fn[i + 1] in ['0'..'9']) then
    begin
      j := i + 1;
      while (j <= Length(fn)) and (fn[j] in ['0'..'9']) do Inc(j);
      if (j <= Length(fn)) and (fn[j] = 'c') then
      begin
        k := j + 1;
        while (k <= Length(fn)) and (fn[k] in ['0'..'9']) do Inc(k);
        while (k <= Length(fn)) and (fn[k] in ['a'..'z', 'A'..'Z']) do Inc(k);
        Result := Copy(fn, i, k - i);
        Exit;
      end;
    end;
    Inc(i);
  end;
end;

// 本机 GPU 能力等级: 0=没有独显(或核显) 1=老独显 2=现代独显
function GPUCapacityClass(const GPUName: string): Integer;
var
  n: string;
begin
  Result := 0;
  n := UpperCase(GPUName);
  if n = '' then Exit;
  if Pos('NVIDIA', n) > 0 then
  begin
    if (Pos('RTX', n) > 0) or (Pos('GTX 16', n) > 0) or (Pos('GTX 10', n) > 0) or
       (Pos('GTX 20', n) > 0) or (Pos('GTX 30', n) > 0) or (Pos('GTX 40', n) > 0) or
       (Pos('GTX 50', n) > 0) or (Pos('T4', n) > 0) or (Pos('A10', n) > 0) or
       (Pos('L4', n) > 0) or (Pos('A100', n) > 0) or (Pos('H100', n) > 0) then
      Result := 2
    else
      Result := 1;
  end
  else if (Pos('AMD', n) > 0) or (Pos('RADEON', n) > 0) then
  begin
    if (Pos('RX 5', n) > 0) or (Pos('RX 6', n) > 0) or (Pos('RX 7', n) > 0) or
       (Pos('RX 9', n) > 0) or (Pos('PRO W', n) > 0) then
      Result := 2
    else
      Result := 1;
  end;
end;

function ListKataGoModels(out Models: TKataModelArr; out Sizes: TKataSizeArr): Integer;
var
  d, Mask, t: string;
  sr: TSearchRec;
  names: array of string;
  sz: array of Int64;
  i, j, n: Integer;
  tz: Int64;
begin
  SetLength(Models, 0); SetLength(Sizes, 0);
  d := KataDir;
  if d = '' then Exit(0);
  n := 0;
  for i := 0 to 1 do
  begin
    if i = 0 then Mask := d + 'pachi\*.bin.gz' else Mask := d + 'pachi\*.bin';
    if System.SysUtils.FindFirst(Mask, faAnyFile, sr) = 0 then
    begin
      repeat
        if (sr.Attr and faDirectory) = 0 then
        begin
          SetLength(names, n + 1); SetLength(sz, n + 1);
          names[n] := sr.Name; sz[n] := sr.Size; Inc(n);
        end;
      until System.SysUtils.FindNext(sr) <> 0;
      System.SysUtils.FindClose(sr);
    end;
  end;
  // 冒泡: 体积从大到小
  for i := 0 to n - 2 do
    for j := 0 to n - 2 - i do
      if sz[j] < sz[j + 1] then
      begin
        tz := sz[j]; sz[j] := sz[j + 1]; sz[j + 1] := tz;
        t := names[j]; names[j] := names[j + 1]; names[j + 1] := t;
      end;
  SetLength(Models, n); SetLength(Sizes, n);
  for i := 0 to n - 1 do
  begin
    Models[i] := names[i]; Sizes[i] := sz[i];
  end;
  Result := n;
end;

function FindKataGoEx(out Info: TKataGoInfo; DoProbe: Boolean; const NetSel: string): Boolean;
var
  d, exe: string;
  i, n, MaxMB: Integer;
  gpuName: string;
  hasNV: Boolean;
  ms: TKataModelArr;
  sz: TKataSizeArr;

begin
  Info.Exe := ''; Info.Model := ''; Info.Cfg := ''; Info.IsGPU := False;
  Info.GPUName := ''; Info.HasNVidia := False; Info.GPUNote := '';
  Info.NetNote := ''; Info.NetClass := 0;
  d := KataDir;
  if d = '' then Exit(False);
  gpuName := DetectGPUName;
  hasNV := HasNvidiaDriver or (Pos('NVIDIA', UpperCase(gpuName)) > 0);
  Info.GPUName := gpuName;
  Info.HasNVidia := hasNV;
  // 有 NVIDIA 显卡就优先用 GPU 版(顺序: TensorRT > CUDA > 通用 GPU > OpenCL)
  exe := '';
  if hasNV then
    for i := 0 to High(KATA_GPU_EXES) do
      if FileExists(d + 'pachi\' + KATA_GPU_EXES[i]) then
      begin
        exe := KATA_GPU_EXES[i];
        Info.IsGPU := True;
        Break;
      end;
  // 没检测到显卡 / 没放 GPU 版 -> 回退 CPU 版
  if exe = '' then
    if FileExists(d + 'pachi\katago_cpu.exe') then
      exe := 'katago_cpu.exe'
    else
      Exit(False);
  Info.Exe := d + 'pachi\' + exe;
  if FileExists(d + 'pachi\katago.cfg') then Info.Cfg := 'katago.cfg';
  // 网络: 用户指定优先; 否则按本机 GPU 性能挑能带动的最大网络
  Info.NetClass := GPUCapacityClass(gpuName);
  if (NetSel <> '') and FileExists(d + 'pachi\' + NetSel) then
    Info.Model := NetSel
  else
  begin
    // 能力等级 -> 能带动的最大网络体积
    if Info.NetClass >= 2 then MaxMB := 300 else MaxMB := 24;
    n := ListKataGoModels(ms, sz);
    if n = 0 then Exit(False);
    Info.Model := ms[n - 1];                 // 兜底: 最小的那个
    for i := 0 to n - 1 do
      if sz[i] <= Int64(MaxMB) * 1024 * 1024 then
      begin
        Info.Model := ms[i];
        if i > 0 then
          Info.NetNote := Format('%s 本机带不动，已跳过', [ShortNetName(ms[0])]);
        Break;
      end;
  end;
  if Info.Model = '' then Exit(False);
  // GPU 版先试跑一次, 跑不起来(显卡不支持/驱动太老)就回退 CPU 版
  if DoProbe and Info.IsGPU and (GProbeKey <> Info.Exe + '|' + Info.Model) then
  begin
    GProbeOK := ProbeKataGo(Info.Exe, Info.Cfg, Info.Model, 12000);
    GProbeKey := Info.Exe + '|' + Info.Model;
  end;
  // 只要探针跑过(本次或之前), 结果说不行就回退 CPU
  if Info.IsGPU and (GProbeKey = Info.Exe + '|' + Info.Model) and (not GProbeOK) then
  begin
    Info.IsGPU := False;
    Info.GPUNote := 'GPU 版无法运行';
    if FileExists(d + 'pachi\katago_cpu.exe') then
      Info.Exe := d + 'pachi\katago_cpu.exe'
    else
      Exit(False);
  end;
  Result := True;
end;

function FindKataGo(out aExe, aModel, aCfg: string): Boolean;
var
  Info: TKataGoInfo;
begin
  Result := FindKataGoEx(Info);
  aExe := Info.Exe;
  aModel := Info.Model;
  aCfg := Info.Cfg;
end;

{ ---------------- 读取线程 ---------------- }

constructor TGtpReader.Create(AOwner: TGtpEngine; AH: THandle);
begin
  inherited Create(True);
  FOwner := AOwner;
  FH := AH;
  FreeOnTerminate := False;
  Resume;
end;

procedure TGtpReader.Execute;
var
  buf: array[0..2047] of AnsiChar;
  n: DWORD;
  s: AnsiString;
  i: Integer;
begin
  s := '';
  while not Terminated do
  begin
    if not ReadFile(FH, buf[0], SizeOf(buf), n, nil) then Break;
    if n = 0 then Break;
    for i := 0 to Integer(n) - 1 do
    begin
      if buf[i] = #10 then
      begin
        FOwner.PushLine(string(s));
        s := '';
      end
      else if buf[i] <> #13 then
        s := s + buf[i];
    end;
  end;
  FOwner.MarkDead;
end;

{ ---------------- 引擎 ---------------- }

constructor TGtpEngine.Create(const aExe: string; const aArgs: string);
var
  sa: TSecurityAttributes;
  si: TStartupInfo;
  pi: TProcessInformation;
  cmd: string;
  hInR, hInW, hOutR, hOutW: THandle;
  OldErrMode: UINT;
begin
  inherited Create;
  FExe := aExe;
  FArgs := aArgs;
  FDead := False;
  FLines := TStringList.Create;
  InitializeCriticalSection(FLock);
  FillChar(sa, SizeOf(sa), 0);
  sa.nLength := SizeOf(sa);
  sa.bInheritHandle := True;
  if not CreatePipe(hInR, hInW, @sa, 0) then
    raise Exception.Create('创建输入管道失败');
  if not CreatePipe(hOutR, hOutW, @sa, 0) then
  begin
    CloseHandle(hInR); CloseHandle(hInW);
    raise Exception.Create('创建输出管道失败');
  end;
  SetHandleInformation(hInW, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(hOutR, HANDLE_FLAG_INHERIT, 0);
  FhNull := CreateFile('\\.\NUL', GENERIC_WRITE,
    FILE_SHARE_READ or FILE_SHARE_WRITE, @sa, OPEN_EXISTING, 0, 0);
  FillChar(si, SizeOf(si), 0);
  si.cb := SizeOf(si);
  si.dwFlags := STARTF_USESTDHANDLES;
  si.hStdInput := hInR;
  si.hStdOutput := hOutW;
  si.hStdError := FhNull;
  cmd := '"' + aExe + '"';
  if aArgs <> '' then cmd := cmd + ' ' + aArgs;
  FillChar(pi, SizeOf(pi), 0);
  // 引擎缺 dll 时系统会弹模态框"找不到 xxx.dll"把界面卡死, 这里把弹窗关掉,
  // 让 CreateProcess 直接失败, 上层就能回退到 CPU 版。
  OldErrMode := SetErrorMode(SEM_FAILCRITICALERRORS or SEM_NOOPENFILEERRORBOX);
  try
    if not CreateProcess(nil, PChar(cmd), nil, nil, True, CREATE_NO_WINDOW, nil,
      PChar(ExtractFilePath(aExe)), si, pi) then
    begin
      CloseHandle(hInR); CloseHandle(hInW);
      CloseHandle(hOutR); CloseHandle(hOutW);
      raise Exception.CreateFmt('无法启动引擎: %s', [aExe]);
    end;
  finally
    SetErrorMode(OldErrMode);
  end;
  CloseHandle(hInR);
  CloseHandle(hOutW);
  CloseHandle(pi.hThread);
  FProc := pi.hProcess;
  FhWrite := hInW;
  FhRead := hOutR;
  FReader := TGtpReader.Create(Self, FhRead);
end;

destructor TGtpEngine.Destroy;
begin
  if FProc <> 0 then
  begin
    // 先礼后兵: quit 之后等它自己收尾(它会关掉自己拉起的子引擎), 超时才强杀
    Send('quit', 3000);
    WaitForSingleObject(FProc, 4000);
    if FReader <> nil then
    begin
      FReader.Terminate;
      FReader.Free;
      FReader := nil;
    end;
    TerminateProcess(FProc, 0);
    CloseHandle(FProc);
    FProc := 0;
  end;
  if FhWrite <> 0 then CloseHandle(FhWrite);
  if FhRead <> 0 then CloseHandle(FhRead);
  if FhNull <> 0 then CloseHandle(FhNull);
  FreeAndNil(FLines);
  DeleteCriticalSection(FLock);
  inherited Destroy;
end;

procedure TGtpEngine.PushLine(const s: string);
begin
  if s = '' then Exit;
  EnterCriticalSection(FLock);
  try
    FLines.Add(s);
  finally
    LeaveCriticalSection(FLock);
  end;
  if Length(FLog) < 8000 then FLog := FLog + s + #13#10;
end;

procedure TGtpEngine.MarkDead;
begin
  FDead := True;
end;

function TGtpEngine.Alive: Boolean;
begin
  Result := (not FDead) and (FProc <> 0);
end;

function TGtpEngine.SendEx(const Cmd: string; TimeoutMs: Integer;
  const ExtraTerm: string; SkipEmptyAck: Boolean): string;
var
  s: AnsiString;
  n: DWORD;
  t0: DWORD;
  done: Boolean;
  i, k: Integer;
  resp: string;
begin
  Result := '';
  if not Alive then Exit('? 引擎已退出');
  s := AnsiString(Cmd + #10);
  if not WriteFile(FhWrite, s[1], Length(s), n, nil) then
  begin
    FDead := True;
    Exit('? 写入引擎失败');
  end;
  t0 := GetTickCount;
  repeat
    done := False;
    resp := '';
    EnterCriticalSection(FLock);
    try
      for i := 0 to FLines.Count - 1 do
      begin
        if FLines[i] = '' then Continue;
        if (FLines[i][1] = '=') or (FLines[i][1] = '?') then
        begin
          // KataGo 的分析命令会先回一个空 '=' 应答, 之后才流式输出, 不能当结束
          if SkipEmptyAck and (FLines[i][1] = '=') and
             (Trim(Copy(FLines[i], 2, MaxInt)) = '') then Continue;
        end
        else if not ((ExtraTerm <> '') and
          SameText(Copy(FLines[i], 1, Length(ExtraTerm)), ExtraTerm)) then Continue;
        for k := 0 to i do
        begin
          if resp <> '' then resp := resp + #10;
          resp := resp + FLines[k];
        end;
        for k := 1 to i + 1 do FLines.Delete(0);
        done := True;
        Break;
      end;
    finally
      LeaveCriticalSection(FLock);
    end;
    if not done then Sleep(4);
  until done or FDead or (GetTickCount - t0 > DWORD(TimeoutMs));
  if not done then
  begin
    if FDead then Result := '? 引擎无响应（已退出）'
    else Result := '? 引擎超时';
  end
  else
    Result := resp;
end;

function TGtpEngine.Send(const Cmd: string; TimeoutMs: Integer): string;
begin
  Result := SendEx(Cmd, TimeoutMs, '');
end;

function TGtpEngine.Analyze(const c: string; TimeoutMs: Integer;
  out WinRate: Double): string;
var
  txt, s: string;
  i, k: Integer;
  parts: TStringList;
begin
  Result := '';
  WinRate := -1;
  txt := SendEx('kata-genmove_analyze ' + c + ' 1000', TimeoutMs, 'play ', True);
  if (txt = '') or (txt[1] = '?') then Exit;
  parts := TStringList.Create;
  try
    parts.Delimiter := ' ';
    parts.StrictDelimiter := True;
    while txt <> '' do
    begin
      i := Pos(#10, txt);
      if i = 0 then
      begin
        s := txt;
        txt := '';
      end
      else
      begin
        s := Copy(txt, 1, i - 1);
        txt := Copy(txt, i + 1, MaxInt);
      end;
      if s = '' then Continue;
      if SameText(Copy(s, 1, 10), 'info move ') then
      begin
        parts.DelimitedText := s;
        // 一行 info 里排了所有候选着法, 第一个 winrate 才是根着法的,
        // 后面那些属于各条 PV, 拿错了会得到完全错误的胜率
        for k := 0 to parts.Count - 2 do
          if parts[k] = 'winrate' then
          begin
            WinRate := StrToFloatDef(parts[k + 1], -1);
            Break;
          end;
      end
      else if SameText(Copy(s, 1, 5), 'play ') then
        Result := Trim(Copy(s, 6, MaxInt));
    end;
  finally
    parts.Free;
  end;
end;

function TGtpEngine.Cmd(const c: string; TimeoutMs: Integer): string;
var
  r: string;
begin
  r := Send(c, TimeoutMs);
  FLastErr := (r <> '') and (r[1] = '?');
  if (r <> '') and ((r[1] = '=') or (r[1] = '?')) then
  begin
    if Length(r) > 2 then Result := Trim(Copy(r, 3, MaxInt))
    else Result := '';
  end
  else
    Result := r;
end;

end.
