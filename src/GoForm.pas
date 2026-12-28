unit GoForm;
{ 围棋主窗体：纯代码创建控件（不依赖 .dfm），MCTS 搜索在工作线程中进行 }

interface

uses
  Windows, Messages, SysUtils, Classes, Graphics, Controls, Forms, StdCtrls,
  ExtCtrls, Dialogs, GoCore, GoUtil, GoEngine, GoGtpClient;

type
  TSearchDone = procedure(Move: Integer; WinRate: Double; Sims: Integer;
    Ms: Double) of object;

  { 工作线程：克隆局面 -> 搜索 -> 回主线程报告 }
  TSearchThread = class(TThread)
  private
    FMode: Integer;                  // 0 = MCTS+RAVE, 1 = Pachi, 2 = KataGo
    FMoveLog: string;                // 外部引擎需要复现的着法序列
    FExt: TGtpEngine;
    FThinkSec: Integer;
    FSize, FKomi100: Integer;
    FKomi: Double;
    FSt: TBoardState;
    FCfg: TEngineConfig;
    FOnDone: TSearchDone;
    FMove: Integer;
    FWin: Double;
    FSims: Integer;
    FMs: Double;
  protected
    procedure Execute; override;
    procedure Report;
  public
    constructor Create(ASize: Integer; AKomi: Double; const St: TBoardState;
      const Cfg: TEngineConfig; AMode: Integer;
      AOnDone: TSearchDone; AExt: TGtpEngine = nil; const AMoveLog: string = '';
      AThinkSec: Integer = 3);
  end;

type
  // 后台试跑 GPU 版: 启动时不阻塞界面
  TProbeThread = class(TThread)
  public
    Res: TKataGoInfo;
    OK: Boolean;
    NetSel: string;
    procedure Execute; override;
  end;

  TGoForm = class(TForm)
  private
    FBoard: TBoard;
    FEngine: TMctsEngine;
    FExt: TGtpEngine;
    FExtExe: string;
    FExtModel: string;                 // KataGo 当前加载的网络, 换网络要重启引擎
    FKG: TKataGoInfo;                  // 最近一次 KataGo 查找结果(含本机显卡检测)
    FProbe: TProbeThread;              // 后台试跑 GPU 版的线程
    FExtKind: Integer;                 // 1 = Pachi, 2 = KataGo
    FConfig: TEngineConfig;
    FWorker: TSearchThread;
    FMoves: array of Integer;          // 着法历史(用于 SGF / 悔棋 / 手数)
    FHumanColor: Byte;                 // 人执何色
    FThinking: Boolean;
    FShowTerritory: Boolean;
    FShowNumbers: Boolean;
    FHover: Integer;
    FBmp: TBitmap;                     // 离屏缓冲, 消除重绘闪烁
    FAIMode: Integer;                  // 0 = MCTS+RAVE, 1 = Pachi, 2 = KataGo
    FStatus, FInfo: TLabel;
  FcbAI: TComboBox;
  FcbStr: TComboBox;
  FcbTime: TComboBox;
  FcbNet: TComboBox;
  FNetHint: TLabel;
  FNetSel: string;                     // 用户选的网络文件名, 空 = 自动
  FNetModels: TKataModelArr;           // 网络列表(与 FcbNet 的 1..n 项对应)
    Fpb: TPaintBox;
    FpnlTop: TPanel;
    FLastWin: Double;
    FWinColor: Integer;                // FLastWin 是哪一方的胜率
    FTimeLimitSec: Integer;            // 每手限时秒数, 0 = 不限
    FByoTotal: Integer;                // 读秒机会次数
    FByoLeft: array[BBlack..BWhite] of Integer;   // 各方剩余读秒次数
    FTimeLeft: Double;                 // 本手剩余秒数
    FInByo: Boolean;                   // 本手是否已进入读秒
    FClockSide: Integer;               // 计时器当前在替谁走: 0 = 没在走
    FTimeout: Boolean;                 // 已超时判负
    FTimer: TTimer;                    // 每手计时的秒表
    procedure BuildUI;
    procedure NewGame(ASize: Integer; AKomi: Double);
    procedure UpdateStatus;
    function  CellRect(p: TPoint): TRect;
    function  PointOf(X, Y: Integer): TPoint;
    function  Margin: Integer;
    function  OriginX: Integer;
    function  CellSize: Double;
    procedure PaintBoard(Sender: TObject);
    procedure BoardMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure BtnNew(Sender: TObject);
    procedure BtnUndo(Sender: TObject);
    procedure BtnGo(Sender: TObject);
    procedure BtnPass(Sender: TObject);
    procedure BtnResign(Sender: TObject);
    procedure BtnTerritory(Sender: TObject);
    procedure BtnSaveSGF(Sender: TObject);
    procedure BtnLoadSGF(Sender: TObject);
    procedure BtnSwap(Sender: TObject);
    procedure BtnLevelChange(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure BtnAIChange(Sender: TObject);
    procedure BtnNetChange(Sender: TObject);
    procedure ReloadNetList;
    procedure UpdateNetHint;
    procedure BtnStrengthChange(Sender: TObject);
    procedure CbTimeChange(Sender: TObject);
    procedure TickTime(Sender: TObject);
    procedure ArmClock;
    procedure LoseOnTime;
    procedure DoHumanMove(p: TPoint);
    procedure InvalidatePoint(p: TPoint);
    procedure StartSearch;
    procedure SearchDone(Move: Integer; WinRate: Double; Sims: Integer; Ms: Double);
    function  ApplyMove(p: TPoint): Boolean;
    procedure UndoOne;
    function  MoveLogStr: string;
    function  ThinkSec: Integer;
    procedure ProbeDone(Sender: TObject);
    function  SaveSGFText: string;
    procedure LoadSGFText(const s: string);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

var
  MainForm: TGoForm;

implementation

procedure TProbeThread.Execute;
begin
  OK := FindKataGoEx(Res, True, NetSel);
end;

// 把检测结果拼成信息行文本
function NetClassText(c: Integer): string;
begin
  case c of
    2: Result := '现代独显';
    1: Result := '老独显';
  else
    Result := '无独显/核显';
  end;
end;

function DetectCaption(const K: TKataGoInfo): string;
var
  net: string;
begin
  net := ShortNetName(K.Model);
  if K.NetNote <> '' then net := net + '（' + K.NetNote + '）';
  if K.IsGPU then
    Result := Format('本机检测：显卡 %s ｜ KataGo → GPU 版（%s）· 网络 %s',
      [K.GPUName, ExtractFileName(K.Exe), net])
  else if K.GPUNote <> '' then
    Result := Format('本机检测：显卡 %s（%s，已回退 CPU 版）｜ 网络 %s',
      [K.GPUName, K.GPUNote, net])
  else if K.GPUName <> '' then
    Result := Format('本机检测：显卡 %s（没有 GPU 版引擎）｜ KataGo → CPU 版 · 网络 %s',
      [K.GPUName, net])
  else
    Result := Format('本机检测：未检测到独立显卡 ｜ KataGo → CPU 版 · 网络 %s', [net]);
end;



const
  Cols = 'ABCDEFGHJKLMNOPQRST';

function LastToken(const s: string): string;
var
  i: Integer;
begin
  Result := '';
  i := Length(s);
  while i > 0 do
  begin
    while (i > 0) and (s[i] <= ' ') do Dec(i);
    Result := '';
    while (i > 0) and (s[i] > ' ') do
    begin
      Result := s[i] + Result;
      Dec(i);
    end;
    if Result <> '' then Exit;
  end;
end;

// GTP 着法串 -> 点; pass/resign 也认
function ParseGtpMove(const resp: string; b: TBoard; out p: TPoint): Boolean;
var
  u: string;
begin
  Result := False;
  p := PassMove;
  u := UpperCase(LastToken(resp));
  if (u = '') or (u = 'PASS') then Exit(True);
  if u = 'RESIGN' then
  begin
    p := ResignMove;
    Exit(True);
  end;
  p := b.StrToCoord(u);      // 内部按 Pt(col, Size-row) 换算, 别手写
  Result := p >= 0;
end;

{ ---------------- 工作线程 ---------------- }

constructor TSearchThread.Create(ASize: Integer; AKomi: Double;
  const St: TBoardState; const Cfg: TEngineConfig; AMode: Integer;
  AOnDone: TSearchDone; AExt: TGtpEngine;
  const AMoveLog: string; AThinkSec: Integer);
begin
  inherited Create(True);
  FExt := AExt;
  FMoveLog := AMoveLog;
  FThinkSec := AThinkSec;
  FreeOnTerminate := True;
  FSize := ASize;
  FKomi := AKomi;
  FSt := St;
  FCfg := Cfg;
  FMode := AMode;
  FOnDone := AOnDone;
end;

procedure TSearchThread.Execute;
var
  b: TBoard;
  cfg: TEngineConfig;
  e: TMctsEngine;
  v: Double;
  t0: Double;
  toks: TStringList;
  cl, r: string;
  i: Integer;
begin
  t0 := NowSec;
  // 换种子, 否则同一局面永远走同一步
  cfg := FCfg;
  cfg.Seed := GetTickCount xor (Random(1 shl 20));
  if cfg.Seed = 0 then cfg.Seed := 12345;
  b := TBoard.Create(FSize, FKomi);
  e := nil;
  try
    b.LoadState(FSt);
    if (FMode = 1) or (FMode = 2) then
    begin
      // 外部 GTP 引擎: 复现全部着法, 再让它思考
      if FExt = nil then
      begin
        FMove := ResignMove;
        Exit;
      end;
      FExt.Cmd('boardsize ' + IntToStr(FSize), 10000);
      FExt.Cmd('komi ' + FloatToStr(FKomi), 10000);
      FExt.Cmd('clear_board', 10000);
      toks := TStringList.Create;
      try
        toks.Delimiter := ' ';
        toks.StrictDelimiter := True;
        toks.DelimitedText := FMoveLog;
        for i := 0 to toks.Count - 1 do
        begin
          if toks[i] = '' then Continue;
          if (i mod 2) = 0 then cl := 'B' else cl := 'W';
          if SameText(toks[i], 'pass') then
            FExt.Cmd('play ' + cl + ' pass', 10000)
          else
            FExt.Cmd('play ' + cl + ' ' + toks[i], 10000);
        end;
      finally
        toks.Free;
      end;
      FExt.Cmd(Format('time_settings 0 %d 1', [FThinkSec]), 10000);
      if b.ToMove = BBlack then cl := 'B' else cl := 'W';
      if FMode = 2 then
      begin
        // KataGo: kata-genmove_analyze 同时返回着法和胜率(行棋方视角)
        r := FExt.Analyze(cl, (FThinkSec + 60) * 1000, v);
      end
      else
      begin
        r := FExt.Cmd('genmove ' + cl, (FThinkSec + 60) * 1000);
        v := -1;
      end;
      FWin := v;           // Pachi 不给胜率, 这里是 -1
      FSims := 0;
      if not ParseGtpMove(r, b, FMove) then FMove := PassMove;
    end
    else
    begin
      e := TMctsEngine.Create(b, cfg);
      FMove := e.GenMove;
      FWin := e.WinRate;
      FSims := e.Simulations;
    end;
    FMs := (NowSec - t0) * 1000;
  finally
    e.Free;
    b.Free;
  end;
  Synchronize(Report);
end;

procedure TSearchThread.Report;
begin
  if Assigned(FOnDone) then
    FOnDone(FMove, FWin, FSims, FMs);
end;

{ ---------------- 窗体 ---------------- }

constructor TGoForm.Create(AOwner: TComponent);
begin
  // 纯代码建界面: 绕过 .dfm 资源加载
  inherited CreateNew(AOwner, 0);
  FConfig := DefaultConfig;
  FConfig.Sims := 12000;
  FHumanColor := BBlack;
  FByoTotal := 3;
  FByoLeft[BBlack] := 3;
  FByoLeft[BWhite] := 3;
  BuildUI;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 200;
  FTimer.OnTimer := TickTime;
  FTimer.Enabled := True;
  if (ParamCount >= 1) and SameText(ParamStr(1), 'ext') then
  begin
    FAIMode := 1;
    FcbAI.ItemIndex := 1;
  end;
  // 命令行: GoDelphi.exe katago  ->  启动即用 KataGo
  if (ParamCount >= 1) and SameText(ParamStr(1), 'katago') then
  begin
    FAIMode := 2;
    FcbAI.ItemIndex := 2;
  end;
  NewGame(9, 6.5);
  // 开机自检: 显卡 + KataGo 引擎版本, 直接显示在信息行。
  // 先快速检测(DoProbe=False)让界面立刻出来, 再开后台线程试跑 GPU 版,
  // 因为 OpenCL 首次要调参, 同步试跑可能几十秒。
  ReloadNetList;
  if FindKataGoEx(FKG, False, FNetSel) then
  begin
    FInfo.Caption := DetectCaption(FKG);
    UpdateNetHint;
    if FKG.IsGPU then FcbAI.Items[2] := 'AI: KataGo(GPU)';
    FcbAI.ItemIndex := FAIMode;   // 改 Items 会把 ItemIndex 清掉, 这里补回来
    FProbe := TProbeThread.Create(True);
    FProbe.NetSel := FNetSel;
    FProbe.FreeOnTerminate := True;
    FProbe.OnTerminate := ProbeDone;
    FProbe.Resume;
  end
  else
    FInfo.Caption := '本机检测：未找到 KataGo（pachi\ 目录下需要可执行文件和网络）';
end;

destructor TGoForm.Destroy;
begin
  if Assigned(FWorker) then
    FWorker.Terminate;
  FBmp.Free;
  FEngine.Free;
  FExt.Free;
  FBoard.Free;
  inherited;
end;

procedure TGoForm.BuildUI;
var
  i: Integer;
  b: TButton;
  cb: TComboBox;
  lbl: TLabel;
begin
  Caption := 'MicroGo - Delphi 围棋 (MCTS + RAVE)';
  Scaled := False;                     // 关闭 DPI 自动缩放, 坐标即像素
  ClientWidth := 1074;
  ClientHeight := 780;
  Position := poScreenCenter;
  BorderStyle := bsSizeable;
  Font.Name := 'Microsoft YaHei';
  Font.Height := -13;

  FpnlTop := TPanel.Create(Self);
  FpnlTop.Parent := Self;
  FpnlTop.Align := alTop;
  FpnlTop.Height := 68;
  FpnlTop.BevelOuter := bvNone;
  FpnlTop.ParentBackground := False;

  // 第二行: 网络选择(自动 = 按本机 GPU 性能挑)
  lbl := TLabel.Create(Self);
  lbl.Parent := FpnlTop; lbl.Left := 6; lbl.Top := 41; lbl.Width := 40;
  lbl.Caption := '网络:';
  FcbNet := TComboBox.Create(Self);
  FcbNet.Parent := FpnlTop;
  FcbNet.Left := 48; FcbNet.Top := 38; FcbNet.Width := 220;
  FcbNet.Style := csDropDownList;
  FcbNet.OnChange := BtnNetChange;
  FNetHint := TLabel.Create(Self);
  FNetHint.Parent := FpnlTop; FNetHint.Left := 296; FNetHint.Top := 41; FNetHint.Width := 420;
  FNetHint.Caption := '';

  b := TButton.Create(Self);
  b.Parent := FpnlTop; b.Left := 6; b.Top := 5; b.Width := 62; b.Caption := '新局';
  b.OnClick := BtnNew;

  b := TButton.Create(Self);
  b.Parent := FpnlTop; b.Left := 72; b.Top := 5; b.Width := 62; b.Caption := '悔棋';
  b.OnClick := BtnUndo;

  b := TButton.Create(Self);
  b.Parent := FpnlTop; b.Left := 138; b.Top := 5; b.Width := 62; b.Caption := '让AI走';
  b.OnClick := BtnGo;

  b := TButton.Create(Self);
  b.Parent := FpnlTop; b.Left := 204; b.Top := 5; b.Width := 62; b.Caption := '停一手';
  b.OnClick := BtnPass;

  b := TButton.Create(Self);
  b.Parent := FpnlTop; b.Left := 270; b.Top := 5; b.Width := 62; b.Caption := '认输';
  b.OnClick := BtnResign;

  b := TButton.Create(Self);
  b.Parent := FpnlTop; b.Left := 336; b.Top := 5; b.Width := 62; b.Caption := '形势图';
  b.OnClick := BtnTerritory;

  b := TButton.Create(Self);
  b.Parent := FpnlTop; b.Left := 402; b.Top := 5; b.Width := 62; b.Caption := '执黑/白';
  b.OnClick := BtnSwap;

  b := TButton.Create(Self);
  b.Parent := FpnlTop; b.Left := 468; b.Top := 5; b.Width := 62; b.Caption := '存SGF';
  b.OnClick := BtnSaveSGF;

  b := TButton.Create(Self);
  b.Parent := FpnlTop; b.Left := 534; b.Top := 5; b.Width := 62; b.Caption := '读SGF';
  b.OnClick := BtnLoadSGF;

  cb := TComboBox.Create(Self);
  cb.Parent := FpnlTop;
  cb.Left := 714; cb.Top := 6; cb.Width := 104;
  cb.Style := csDropDownList;
  cb.Items.Add('9 路  贴 6.5');
  cb.Items.Add('13 路 贴 6.5');
  cb.Items.Add('19 路 贴 7.5');
  cb.ItemIndex := 0;
  cb.OnChange := BtnLevelChange;
  cb.Name := 'cbSize';

  FcbTime := TComboBox.Create(Self);
  FcbTime.Parent := FpnlTop;
  FcbAI := TComboBox.Create(Self);
  FcbAI.Parent := FpnlTop;
  FcbStr := TComboBox.Create(Self);
  FcbStr.Parent := FpnlTop;
  FcbStr.Left := 604; FcbStr.Top := 6; FcbStr.Width := 104;
  FcbStr.Style := csDropDownList;
  FcbStr.Items.Add('强度: 快');
  FcbStr.Items.Add('强度: 标准');
  FcbStr.Items.Add('强度: 强');
  FcbStr.Items.Add('强度: 30 秒');
  FcbStr.Items.Add('强度: 60 秒');
  FcbStr.ItemIndex := 1;
  FcbStr.OnChange := BtnStrengthChange;

  FcbAI.Left := 824; FcbAI.Top := 6; FcbAI.Width := 150;
  FcbTime.Left := 980; FcbTime.Top := 6; FcbTime.Width := 90;
  FcbTime.Style := csDropDownList;
  FcbTime.Items.Add('限时: 不限');
  FcbTime.Items.Add('限时: 10 秒');
  FcbTime.Items.Add('限时: 20 秒');
  FcbTime.Items.Add('限时: 30 秒');
  FcbTime.Items.Add('限时: 60 秒');
  FcbTime.ItemIndex := 0;
  FcbTime.OnChange := CbTimeChange;
  FcbAI.Style := csDropDownList;
  FcbAI.Items.Add('AI: MCTS+RAVE');
  FcbAI.Items.Add('AI: 外部引擎(Pachi)');
  FcbAI.Items.Add('AI: KataGo(CPU)');
  FcbAI.ItemIndex := 0;
  FcbAI.OnChange := BtnAIChange;
  FAIMode := 0;

  FStatus := TLabel.Create(Self);
  FStatus.Parent := Self;
  FStatus.Align := alBottom;
  FStatus.Height := 22;
  FStatus.Layout := tlCenter;
  FStatus.Caption := '准备开始';

  FInfo := TLabel.Create(Self);
  FInfo.Parent := Self;
  FInfo.Align := alBottom;
  FInfo.Height := 20;
  FInfo.Layout := tlCenter;
  FInfo.Caption := '';

  Fpb := TPaintBox.Create(Self);
  Fpb.Parent := Self;
  Fpb.Align := alClient;
  Fpb.OnPaint := PaintBoard;
  Fpb.OnMouseDown := BoardMouseDown;
  Fpb.OnMouseMove := BoardMouseMove;
  Fpb.OnMouseLeave := nil;
  OnClose := FormClose;
end;

procedure TGoForm.NewGame(ASize: Integer; AKomi: Double);
begin
  FEngine.Free;
  FBoard.Free;
  FBoard := TBoard.Create(ASize, AKomi);
  FEngine := TMctsEngine.Create(FBoard, FConfig);
  SetLength(FMoves, 0);
  FThinking := False;
  FShowTerritory := False;
  FLastWin := -1;                    // -1 = 还没有胜率(别拿 50% 冒充)
  FWinColor := BBlack;
  FTimeout := False;
  FByoLeft[BBlack] := FByoTotal;
  FByoLeft[BWhite] := FByoTotal;
  FClockSide := 0;
  UpdateStatus;
  Fpb.Invalidate;
end;

procedure TGoForm.UpdateStatus;
var
  s: string;
  w: Integer;
begin
  ArmClock;
  if FBoard.ToMove = BBlack then s := '黑方行棋' else s := '白方行棋';
  if FThinking then s := s + '  ·  AI 思考中…';
  // 计时只管人这一方, AI 的思考时间由强度下拉控制
  if FTimeout then
    s := s + '  ·  超时判负'
  else if (FTimeLimitSec > 0) and (FBoard.ToMove = FHumanColor) then
  begin
    if FInByo then
      s := s + Format('  ·  读秒 %d 秒（剩 %d 次）',
        [Trunc(FTimeLeft + 0.999), FByoLeft[FHumanColor]])
    else
      s := s + Format('  ·  剩 %d 秒（读秒 %d 次）',
        [Trunc(FTimeLeft + 0.999), FByoLeft[FHumanColor]]);
  end;
  if FLastWin >= 0 then
  begin
    // FLastWin 是"搜索那一方"的胜率(FWinColor), 换算成黑方的。
    // 不能用 FBoard.ToMove 推断: AI 思考时 ToMove 就是 AI 自己, 会算反。
    if FWinColor = BBlack then w := Round(FLastWin * 100)
    else w := Round((1 - FLastWin) * 100);
    s := s + Format('  ·  黑胜率 %d%%', [w]);
  end;
  s := s + Format('  ·  手数 %d', [Length(FMoves)]);
  FStatus.Caption := s;
  Caption := Format('MicroGo - %d 路  贴目 %.1f', [FBoard.Size, FBoard.Komi]);
end;

{ ---------------- 绘图 ---------------- }

function TGoForm.Margin: Integer;
begin
  Result := Round(CellSize * 0.9) + 8;
end;

function TGoForm.CellSize: Double;
var
  w, h: Integer;
begin
  w := Fpb.ClientWidth;
  h := Fpb.ClientHeight;
  if w > h then w := h;
  Result := (w - 40) / (FBoard.Size + 1);
end;

function TGoForm.OriginX: Integer;
var
  cs: Double;
begin
  cs := CellSize;
  Result := (Fpb.ClientWidth - Round((FBoard.Size - 1) * cs)) div 2;
  if Result < Margin then Result := Margin;
end;

function TGoForm.CellRect(p: TPoint): TRect;
var
  cs: Double;
  x, y: Integer;
begin
  cs := CellSize;
  x := OriginX + Round(FBoard.XOf(p) * cs);
  y := Margin + Round(FBoard.YOf(p) * cs);
  Result := Rect(x - Round(cs / 2), y - Round(cs / 2),
    x + Round(cs / 2), y + Round(cs / 2));
end;

function TGoForm.PointOf(X, Y: Integer): TPoint;
var
  cs: Double;
  col, row: Integer;
begin
  Result := NullMove;
  cs := CellSize;
  col := Round((X - OriginX) / cs);
  row := Round((Y - Margin) / cs);
  if (col < 0) or (col >= FBoard.Size) or (row < 0) or (row >= FBoard.Size) then Exit;
  Result := FBoard.Pt(col, row);
end;

procedure TGoForm.PaintBoard(Sender: TObject);
var
  cs: Double;
  x, y, i, p: Integer;
  r: TRect;
  cx, cy, rad: Integer;
  c: Byte;
  stars: array of TPoint;
  w, h: Integer;
begin
  w := Fpb.ClientWidth;
  h := Fpb.ClientHeight;
  if (w <= 0) or (h <= 0) then Exit;
  // 先画到离屏位图, 最后一次 BitBlt 贴上去。
  // 直接在屏幕 DC 上画的话, 每次鼠标移动都要"擦背景(白) -> 重画整盘",
  // 棋盘就会一直闪/抖。
  if FBmp = nil then
  begin
    FBmp := TBitmap.Create;
    FBmp.PixelFormat := pf24bit;
  end;
  if (FBmp.Width <> w) or (FBmp.Height <> h) then
  begin
    FBmp.Width := w;
    FBmp.Height := h;
  end;
  with FBmp.Canvas do
  begin
    Brush.Style := bsSolid;
    Brush.Color := RGB(222, 184, 120);
    FillRect(Rect(0, 0, w, h));
    cs := CellSize;
    Pen.Style := psSolid;
    Pen.Mode := pmCopy;
    Brush.Style := bsSolid;
    Pen.Color := RGB(60, 40, 20);
    Pen.Width := 1;
    for i := 0 to FBoard.Size - 1 do
    begin
      MoveTo(OriginX, Margin + Round(i * cs));
      LineTo(OriginX + Round((FBoard.Size - 1) * cs), Margin + Round(i * cs));
      MoveTo(OriginX + Round(i * cs), Margin);
      LineTo(OriginX + Round(i * cs), Margin + Round((FBoard.Size - 1) * cs));
    end;
    Pen.Width := 2;
    Brush.Style := bsClear;              // 不填充, 否则会盖掉网格
    Rectangle(OriginX - 1, Margin - 1, OriginX + Round((FBoard.Size - 1) * cs) + 2,
      Margin + Round((FBoard.Size - 1) * cs) + 2);
    // 星位
    SetLength(stars, 0);
    if FBoard.Size = 19 then
      stars := [FBoard.Pt(3,3), FBoard.Pt(9,3), FBoard.Pt(15,3), FBoard.Pt(3,9),
                FBoard.Pt(9,9), FBoard.Pt(15,9), FBoard.Pt(3,15), FBoard.Pt(9,15),
                FBoard.Pt(15,15)]
    else if FBoard.Size = 13 then
      stars := [FBoard.Pt(3,3), FBoard.Pt(9,3), FBoard.Pt(6,6), FBoard.Pt(3,9), FBoard.Pt(9,9)]
    else if FBoard.Size = 9 then
      stars := [FBoard.Pt(2,2), FBoard.Pt(6,2), FBoard.Pt(4,4), FBoard.Pt(2,6), FBoard.Pt(6,6)];
    Brush.Style := bsSolid;
    Brush.Color := RGB(60, 40, 20);
    for i := 0 to High(stars) do
    begin
      r := CellRect(stars[i]);
      cx := (r.Left + r.Right) div 2;
      cy := (r.Top + r.Bottom) div 2;
      Ellipse(cx - 3, cy - 3, cx + 4, cy + 4);
    end;
    // 坐标
    Brush.Style := bsClear;
    Font.Size := 8;
    Font.Color := RGB(50, 30, 10);
    for i := 0 to FBoard.Size - 1 do
    begin
      r := CellRect(FBoard.Pt(i, FBoard.Size - 1));
      TextOut((r.Left + r.Right) div 2 - 4, r.Bottom + 4, string(Cols[1 + i]));
      r := CellRect(FBoard.Pt(0, i));
      TextOut(r.Left - 18, (r.Top + r.Bottom) div 2 - 7, IntToStr(FBoard.Size - i));
    end;
    // 形势图
    if FShowTerritory then
    begin
      // 形势图: 空地归属用小 X 标出来(原来画的是方块, 太占地方)
      Pen.Style := psSolid;
      for p := 0 to MaxPts - 1 do
      begin
        if not FBoard.OnBoard(p) then Continue;
        if FBoard.StoneAt(p) <> BEmpty then Continue;   // 有子的点不画
        i := Round(FEngine.OwnerAt(p) * 255);
        if Abs(i) <= 40 then Continue;
        r := CellRect(p);
        cx := (r.Left + r.Right) div 2;
        cy := (r.Top + r.Bottom) div 2;
        rad := (r.Right - r.Left) div 6;               // 小 X 的半边长, 约 1/3 格
        if rad < 3 then rad := 3;
        // 白空先垫一层深色, 否则木色底上看不清白 X
        if i < 0 then
        begin
          Pen.Color := RGB(90, 60, 30);
          Pen.Width := 3;
          MoveTo(cx - rad, cy - rad); LineTo(cx + rad + 1, cy + rad + 1);
          MoveTo(cx - rad, cy + rad); LineTo(cx + rad + 1, cy - rad - 1);
        end;
        if i > 0 then Pen.Color := RGB(0, 0, 0) else Pen.Color := RGB(255, 255, 255);
        Pen.Width := 2;
        MoveTo(cx - rad, cy - rad); LineTo(cx + rad + 1, cy + rad + 1);
        MoveTo(cx - rad, cy + rad); LineTo(cx + rad + 1, cy - rad - 1);
      end;
      Pen.Width := 1;
      Pen.Color := RGB(60, 40, 20);
    end;
    // 棋子
    for p := 0 to MaxPts - 1 do
    begin
      if not FBoard.OnBoard(p) then Continue;
      c := FBoard.StoneAt(p);
      if (c <> BBlack) and (c <> BWhite) then Continue;
      r := CellRect(p);
      if c = BBlack then
      begin
        Brush.Color := RGB(20, 20, 20);
        Pen.Color := RGB(0, 0, 0);
      end
      else
      begin
        Brush.Color := RGB(250, 250, 250);
        Pen.Color := RGB(120, 120, 120);
      end;
      Ellipse(r.Left, r.Top, r.Right + 1, r.Bottom + 1);
      // 高光
      if c = BBlack then Brush.Color := RGB(70, 70, 70)
      else Brush.Color := RGB(255, 255, 255);
      Pen.Style := psClear;
      cx := r.Left + (r.Right - r.Left) div 3;
      cy := r.Top + (r.Bottom - r.Top) div 3;
      rad := (r.Right - r.Left) div 6;
      Ellipse(cx - rad, cy - rad, cx + rad, cy + rad);
      Pen.Style := psSolid;
    end;
    // 最后一手
    if FBoard.LastMove >= 0 then
    begin
      r := CellRect(FBoard.LastMove);
      Pen.Width := 2;
      Pen.Color := clRed;
      cx := (r.Left + r.Right) div 2;
      cy := (r.Top + r.Bottom) div 2;
      rad := (r.Right - r.Left) div 4;
      Ellipse(cx - rad, cy - rad, cx + rad, cy + rad);
      Pen.Width := 1;
    end;
    // 悬停
    if (FHover >= 0) and (FBoard.StoneAt(FHover) = BEmpty) and not FThinking then
    begin
      r := CellRect(FHover);
      Brush.Style := bsClear;            // 只画圈, 不填充
      Pen.Color := RGB(120, 40, 40);
      Pen.Width := 1;
      cx := (r.Left + r.Right) div 2;
      cy := (r.Top + r.Bottom) div 2;
      rad := (r.Right - r.Left) div 2 - 1;
      Ellipse(cx - rad, cy - rad, cx + rad, cy + rad);
      Pen.Width := 1;
      Brush.Style := bsSolid;
    end;
  end;
  BitBlt(Fpb.Canvas.Handle, 0, 0, w, h, FBmp.Canvas.Handle, 0, 0, SRCCOPY);
end;

{ ---------------- 交互 ---------------- }

procedure TGoForm.BoardMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  p: TPoint;
begin

  p := PointOf(X, Y);
  if p <> FHover then
  begin
    InvalidatePoint(FHover);      // 旧悬停格
    FHover := p;
    InvalidatePoint(FHover);      // 新悬停格
  end;
end;

{ 只让某个交叉点附近重绘: 鼠标移动时不必重画整盘 }
procedure TGoForm.InvalidatePoint(p: TPoint);
var
  r: TRect;
begin
  if (p < 0) or (p >= MaxPts) then Exit;
  if not FBoard.OnBoard(p) then Exit;
  r := CellRect(p);
  InflateRect(r, 8, 8);
  OffsetRect(r, Fpb.Left, Fpb.Top);            // 面板坐标 -> 窗体客户坐标
  InvalidateRect(Self.Handle, @r, False);      // False: 不擦背景, 避免白闪
end;

procedure TGoForm.BoardMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  p: TPoint;
begin

  if FThinking then Exit;
  if FTimeout then Exit;
  if FBoard.ToMove <> FHumanColor then Exit;
  p := PointOf(X, Y);
  if p < 0 then Exit;
  if FBoard.StoneAt(p) <> BEmpty then Exit;
  DoHumanMove(p);
end;

procedure TGoForm.DoHumanMove(p: TPoint);
begin
  if not FBoard.Play(p) then
  begin
    // 说清是哪一条, 并把程序理解的点写出来(排查坐标问题时很有用)
    if p = FBoard.Ko then
      FInfo.Caption := Format('%s 不能落子：劫（请先走别处）', [FBoard.CoordToStr(p)])
    else if FBoard.WouldBeSuicide(p) then
      FInfo.Caption := Format('%s 不能落子：自杀', [FBoard.CoordToStr(p)])
    else
      FInfo.Caption := Format('%s 不能落子（已有子或超劫）', [FBoard.CoordToStr(p)]);
    Exit;
  end;
  FInfo.Caption := '';
  SetLength(FMoves, Length(FMoves) + 1);
  FMoves[High(FMoves)] := p;
  FShowTerritory := False;
  UpdateStatus;
  Fpb.Invalidate;
  if FBoard.LastMove = PassMove then
    FInfo.Caption := '对方停一手';
  // 轮到 AI
  if (not FBoard.GameOver) and (FBoard.ToMove <> FHumanColor) then
    StartSearch;
end;

function TGoForm.ApplyMove(p: TPoint): Boolean;
begin
  Result := FBoard.Play(p);
  if not Result then Exit;
  SetLength(FMoves, Length(FMoves) + 1);
  FMoves[High(FMoves)] := p;
  FShowTerritory := False;
  UpdateStatus;
  Fpb.Invalidate;
end;

function TGoForm.MoveLogStr: string;
var
  i: Integer;
  s: string;
begin
  Result := '';
  for i := 0 to High(FMoves) do
  begin
    if i > 0 then Result := Result + ' ';
    if FMoves[i] = PassMove then s := 'pass'
    else s := FBoard.CoordToStr(FBoard.Pt(FBoard.XOf(FMoves[i]), FBoard.YOf(FMoves[i])));
    Result := Result + s;
  end;
end;

function TGoForm.ThinkSec: Integer;
begin
  case FcbStr.ItemIndex of
    0: Result := 1;
    1: Result := 3;
    2: Result := 10;
    3: Result := 30;
  else
    Result := 60;
  end;
end;

procedure TGoForm.StartSearch;
var
  kexe, kmodel, kcfg, kargs: string;
begin
  if FTimeout then Exit;
  if FThinking then Exit;
  if FBoard.GameOver then
  begin
    FInfo.Caption := '对局结束：' + FBoard.ScoreString;
    Exit;
  end;
  FThinking := True;
  // 记下这次搜索是在为哪一方算, 胜率换算必须按它来
  FWinColor := FBoard.ToMove;
  UpdateStatus;
  if FAIMode = 2 then
  begin
    // KataGo: 自带 GTP 引擎, 支持 9/13/19 路, 还能顺带给胜率
    if not FindKataGoEx(FKG, False, FNetSel) then
    begin
      FThinking := False;
      FInfo.Caption := '没找到 KataGo（pachi\ 下需要可执行文件和 *.bin.gz 网络），已改用内置 MCTS';
      FAIMode := 0; FcbAI.ItemIndex := 0; UpdateStatus; StartSearch; Exit;
    end;
    kexe := FKG.Exe; kmodel := FKG.Model; kcfg := FKG.Cfg;
    if (FExt = nil) or FExt.Dead or (FExtKind <> 2) or (FExt.Exe <> kexe)
      or (FExtModel <> kmodel) then
    begin
      FExt.Free; FExt := nil; FExtKind := 0; FExtModel := '';
      try
        kargs := Format('gtp -config %s -model %s -override-config ' +
          'logToStderr=true,logAllGTPCommunication=false,numSearchThreads=8,' +
          'maxVisits=1000000,maxPlayouts=1000000', [kcfg, kmodel]);
        // GPU(OpenCL) 后端不吃 time_settings, 得用 maxTime 限时, 否则会一直搜下去
        if FKG.IsGPU then
          kargs := kargs + Format(',maxTime=%d', [ThinkSec]);
        FExt := TGtpEngine.Create(kexe, kargs);
        FExtKind := 2;
        FExtModel := kmodel;
      except
        on E: Exception do
        begin
          FThinking := False;
          FInfo.Caption := '启动 KataGo 失败: ' + E.Message;
          FAIMode := 0; FcbAI.ItemIndex := 0; UpdateStatus; Exit;
        end;
      end;
    end;
    FWorker := TSearchThread.Create(FBoard.Size, FBoard.Komi, FBoard.Snapshot,
      FConfig, 2, SearchDone, FExt, MoveLogStr, ThinkSec);
  end
  else if FAIMode = 1 then
  begin
    if FExtExe = '' then FExtExe := FindExternalEngine;
    if FExtExe = '' then
    begin
      FThinking := False;
      FInfo.Caption := '没找到外部引擎（pachi\pachi.exe），已改用内置 MCTS';
      FAIMode := 0;
      FcbAI.ItemIndex := 0;
      UpdateStatus;
      StartSearch;
      Exit;
    end;
    if (FExt = nil) or FExt.Dead or (FExtKind <> 1) then
    begin
      FExt.Free;
      FExt := nil;
      FExtKind := 0;
      try
        FExt := TGtpEngine.Create(FExtExe);
        FExtKind := 1;
      except
        on E: Exception do
        begin
          FThinking := False;
          FInfo.Caption := '启动引擎失败: ' + E.Message;
          FAIMode := 0;
          FcbAI.ItemIndex := 0;
          UpdateStatus;
          Exit;
        end;
      end;
    end;
    FWorker := TSearchThread.Create(FBoard.Size, FBoard.Komi, FBoard.Snapshot,
      FConfig, 1, SearchDone, FExt, MoveLogStr, ThinkSec);
  end
  else
    FWorker := TSearchThread.Create(FBoard.Size, FBoard.Komi, FBoard.Snapshot,
      FConfig, FAIMode, SearchDone);
  FWorker.Start;
end;

procedure TGoForm.SearchDone(Move: Integer; WinRate: Double; Sims: Integer; Ms: Double);
begin
  FThinking := False;
  FWorker := nil;
  FLastWin := WinRate;
  if Move = ResignMove then
  begin
    FInfo.Caption := Format('AI 认输（胜率 %.0f%%）', [WinRate * 100]);
    ShowMessage('AI 认输：' + FBoard.ScoreString);
    UpdateStatus;
    Exit;
  end;
  if FAIMode >= 1 then
  begin
    // 外部引擎: 说秒数才有意义, 说"模拟次数"是 0 没用
    if WinRate < 0 then
      FInfo.Caption := Format('外部引擎思考 %.1f 秒应手', [Ms / 1000])
    else
      FInfo.Caption := Format('KataGo 思考 %.1f 秒，AI 胜率 %.1f%%',
        [Ms / 1000, WinRate * 100]);
  end
  else if WinRate < 0 then
    FInfo.Caption := '外部引擎应手'
  else
    FInfo.Caption := Format('%d 次模拟 / %.0f ms = %.0f 次每秒，AI 胜率 %.1f%%',
      [Sims, Ms, Sims / (Ms / 1000 + 1E-6), WinRate * 100]);
  if not ApplyMove(Move) then
  begin
    FInfo.Caption := Format('引擎返回了非法着法 %s，已停止（请点「新局」）',
      [FBoard.CoordToStr(FBoard.Pt(FBoard.XOf(Move), FBoard.YOf(Move)))]);
    ShowMessage('外部引擎与本地棋盘不同步：' + FInfo.Caption);
    Exit;
  end;
  if FBoard.GameOver then
    FInfo.Caption := FInfo.Caption + '  对局结束：' + FBoard.ScoreString;
end;

{ ---------------- 按钮 ---------------- }

procedure TGoForm.BtnNew(Sender: TObject);
var
  cb: TComboBox;
begin
  if FThinking then Exit;
  cb := TComboBox(FindComponent('cbSize'));
  case cb.ItemIndex of
    0: NewGame(9, 6.5);
    1: NewGame(13, 6.5);
    2: NewGame(19, 7.5);
  end;
end;

procedure TGoForm.BtnUndo(Sender: TObject);
begin
  if FThinking then Exit;
  if Length(FMoves) = 0 then Exit;
  UndoOne;
  // 若轮到 AI 则再退一手
  if (Length(FMoves) > 0) and (FBoard.ToMove <> FHumanColor) then
    UndoOne;
  UpdateStatus;
  Fpb.Invalidate;
end;

procedure TGoForm.UndoOne;
begin
  if Length(FMoves) = 0 then Exit;
  SetLength(FMoves, Length(FMoves) - 1);
  FBoard.Undo;
end;

procedure TGoForm.BtnGo(Sender: TObject);
begin
  if FThinking then Exit;
  StartSearch;
end;

procedure TGoForm.BtnPass(Sender: TObject);
begin
  if FThinking then Exit;
  if FBoard.ToMove <> FHumanColor then Exit;
  ApplyMove(PassMove);
  if not FBoard.GameOver then StartSearch;
end;

procedure TGoForm.BtnResign(Sender: TObject);
begin
  if FThinking then Exit;
  ShowMessage('你认输了。' + FBoard.ScoreString);
end;

procedure TGoForm.BtnTerritory(Sender: TObject);
begin
  if FThinking then Exit;
  FShowTerritory := not FShowTerritory;
  if FShowTerritory then
  begin
    FEngine.EstimateOwner(2000);
    FInfo.Caption := '形势估计：' + FBoard.ScoreString;
  end;
  Fpb.Invalidate;
end;

procedure TGoForm.BtnSwap(Sender: TObject);
begin
  if FThinking then Exit;
  if FHumanColor = BBlack then FHumanColor := BWhite else FHumanColor := BBlack;
  UpdateStatus;
  if FBoard.ToMove <> FHumanColor then StartSearch;
end;

procedure TGoForm.BtnAIChange(Sender: TObject);
var
  kexe, kmodel, kcfg: string;
begin
  FAIMode := FcbAI.ItemIndex;
  if FAIMode = 2 then
  begin
    if not FindKataGoEx(FKG, False, FNetSel) then
      FInfo.Caption := '没找到 KataGo：需要 pachi\katago_cpu.exe 和 *.bin.gz 网络'
    else
    begin
      // 把本机检测结果写出来: 有 GPU 就说明用了哪个 GPU 版, 没有就说明回退了 CPU 版
      FInfo.Caption := DetectCaption(FKG);
      UpdateNetHint;
    end;
  end
  else if FAIMode = 1 then
  begin
    if FExtExe = '' then FExtExe := FindExternalEngine;
    if FExtExe = '' then
      FInfo.Caption := '没找到外部引擎：请把 Pachi 解压到程序目录下的 pachi\ 文件夹'
    else
      FInfo.Caption := '外部引擎: ' + ExtractFileName(FExtExe) +
        '（强度框控制每手思考秒数）';
  end
  else
    FInfo.Caption := '';
end;

procedure TGoForm.UpdateNetHint;
begin
  if FKG.Model = '' then
  begin
    FNetHint.Caption := '';
    Exit;
  end;
  if FNetSel = '' then
    FNetHint.Caption := Format('本机性能：%s ｜ 自动选择 %s',
      [NetClassText(FKG.NetClass), ShortNetName(FKG.Model)])
  else
    FNetHint.Caption := Format('已手动选择 %s ｜ 首次使用需 1~4 分钟自动调优',
      [ShortNetName(FKG.Model)]);
end;

procedure TGoForm.ReloadNetList;
var
  ms: TKataModelArr;
  sz: TKataSizeArr;
  i, n, idx: Integer;
begin
  n := ListKataGoModels(ms, sz);
  FNetModels := ms;
  idx := FcbNet.ItemIndex;
  FcbNet.Items.Clear;
  FcbNet.Items.Add('自动（按本机性能）');
  for i := 0 to n - 1 do
    FcbNet.Items.Add(Format('%s（%d MB）',
      [ShortNetName(ms[i]), sz[i] div (1024 * 1024)]));
  if idx < 0 then idx := 0;
  if idx > FcbNet.Items.Count - 1 then idx := 0;
  FcbNet.ItemIndex := idx;
end;

procedure TGoForm.BtnNetChange(Sender: TObject);
var
  i: Integer;
begin
  if FcbNet.ItemIndex <= 0 then
    FNetSel := ''
  else
  begin
    i := FcbNet.ItemIndex - 1;
    if (i >= 0) and (i < Length(FNetModels)) then
      FNetSel := FNetModels[i]
    else
      FNetSel := '';
  end;
  // 换网络后 KataGo 引擎必须重启(网络是启动参数)
  FExt.Free; FExt := nil; FExtKind := 0; FExtModel := '';
  if FindKataGoEx(FKG, False, FNetSel) then
  begin
    UpdateNetHint;                      // 提示行跟着变, 不管当前是不是 KataGo 模式
    if FAIMode = 2 then
    begin
      FInfo.Caption := DetectCaption(FKG);
      if FProbe = nil then
      begin
        FProbe := TProbeThread.Create(True);
        FProbe.NetSel := FNetSel;
        FProbe.FreeOnTerminate := True;
        FProbe.OnTerminate := ProbeDone;
        FProbe.Resume;
      end;
    end;
  end
  else if FAIMode = 2 then
    FInfo.Caption := '没找到 KataGo 网络';
end;

procedure TGoForm.ProbeDone(Sender: TObject);
var
  idx: Integer;
begin
  if FProbe = nil then Exit;
  if FProbe.NetSel <> FNetSel then
  begin
    FProbe := nil;   // 用户已经换了网络, 这份结果过期了
    Exit;
  end;
  if FProbe.OK then
  begin
    FKG := FProbe.Res;
    // 注意: 给 Items[i] 赋值会把 ItemIndex 清成 -1, 下拉框变成空白, 所以先存后恢复
    idx := FcbAI.ItemIndex;
    if FKG.IsGPU then FcbAI.Items[2] := 'AI: KataGo(GPU)'
    else FcbAI.Items[2] := 'AI: KataGo(CPU)';
    FcbAI.ItemIndex := idx;
    // 只有信息行还停在启动自检时才刷新, 别盖掉对局信息
    if Pos('本机检测', FInfo.Caption) = 1 then
      FInfo.Caption := DetectCaption(FKG);
    UpdateNetHint;
  end;
  FProbe := nil;   // 线程对象由 FreeOnTerminate 自己释放
end;

procedure TGoForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  Action := caFree;
  Application.Terminate;
end;

procedure TGoForm.BtnStrengthChange(Sender: TObject);
begin
  case FcbStr.ItemIndex of
    0: FConfig.Sims := 4000;
    1: FConfig.Sims := 12000;
    2: FConfig.Sims := 30000;
    3: FConfig.Sims := 60000;
  else
    FConfig.Sims := 120000;
  end;
end;

{ ---------------- 每手计时 + 读秒 ---------------- }

procedure TGoForm.CbTimeChange(Sender: TObject);
begin
  case FcbTime.ItemIndex of
    0: FTimeLimitSec := 0;
    1: FTimeLimitSec := 10;
    2: FTimeLimitSec := 20;
    3: FTimeLimitSec := 30;
    4: FTimeLimitSec := 60;
  else
    FTimeLimitSec := 0;
  end;
  // 换时限 = 重新给双方读秒机会
  FByoLeft[BBlack] := FByoTotal;
  FByoLeft[BWhite] := FByoTotal;
  FTimeout := False;
  FClockSide := 0;
  UpdateStatus;
end;

// 轮到人下的时候把计时器重新上好: 每手从时限重新开始, 读秒状态清空
procedure TGoForm.ArmClock;
begin
  if FBoard.ToMove = FHumanColor then
  begin
    if FClockSide <> FHumanColor then
    begin
      FClockSide := FHumanColor;
      FInByo := False;
      FTimeLeft := FTimeLimitSec;
    end;
  end
  else
    FClockSide := 0;
end;

procedure TGoForm.LoseOnTime;
begin
  FTimeout := True;
  FTimeLeft := 0;
  FInfo.Caption := '超时判负：读秒机会已用完';
  UpdateStatus;
  ShowMessage('超时判负。' + FBoard.ScoreString);
end;

procedure TGoForm.TickTime(Sender: TObject);
begin
  // 先判 FTimeout: 否则 ShowMessage 的模态循环里还会继续进来
  if FTimeout or FThinking then Exit;
  if FTimeLimitSec <= 0 then Exit;
  if FBoard.ToMove <> FHumanColor then Exit;
  if FClockSide <> FHumanColor then Exit;
  FTimeLeft := FTimeLeft - FTimer.Interval / 1000.0;
  if FTimeLeft <= 0 then
  begin
    if FByoLeft[FHumanColor] > 0 then
    begin
      Dec(FByoLeft[FHumanColor]);
      FTimeLeft := FTimeLimitSec;
      FInByo := True;
      FInfo.Caption := Format('读秒！本手还有 %d 秒，读秒机会剩 %d 次',
        [FTimeLimitSec, FByoLeft[FHumanColor]]);
    end
    else
    begin
      LoseOnTime;
      Exit;
    end;
  end;
  UpdateStatus;
end;

procedure TGoForm.BtnLevelChange(Sender: TObject);
begin
  if FThinking then Exit;
  BtnNew(nil);
end;

{ ---------------- SGF ---------------- }

function TGoForm.SaveSGFText: string;
var
  sb: TStringBuilder;
  i: Integer;
  st: TBoardState;
  b: TBoard;
begin
  sb := TStringBuilder.Create;
  try
    sb.Append('(;GM[1]FF[4]CA[UTF-8]AP[MicroGo]SZ[').Append(FBoard.Size).Append(']');
    if FBoard.Komi = Int(FBoard.Komi) then
      sb.Append('KM[').Append(FormatFloat('0', FBoard.Komi)).Append(']')
    else
      sb.Append('KM[').Append(FormatFloat('0.0', FBoard.Komi)).Append(']');
    sb.Append('PB[White]PW[Black]');
    // 从初始空盘重放，得到颜色
    b := TBoard.Create(FBoard.Size, FBoard.Komi);
    try
      for i := 0 to High(FMoves) do
      begin
        if b.ToMove = BBlack then sb.Append(';B[') else sb.Append(';W[');
        if FMoves[i] = PassMove then sb.Append(']')
        else sb.Append(b.SGFCoord(FMoves[i])).Append(']');
        b.PlayFast(FMoves[i]);
      end;
    finally
      b.Free;
    end;
    sb.Append(')');
    Result := sb.ToString;
  finally
    sb.Free;
  end;
end;

procedure TGoForm.LoadSGFText(const s: string);
var
  i, j: Integer;
  t: string;
  col: Char;
  move: TPoint;
begin
  NewGame(FBoard.Size, FBoard.Komi);
  i := 1;
  while i <= Length(s) do
  begin
    if (s[i] = ';') and (i + 1 <= Length(s)) and ((s[i+1] = 'B') or (s[i+1] = 'W')) then
    begin
      j := Pos(']', s, i);
      if j = 0 then Break;
      t := Copy(s, i + 3, j - i - 3);
      move := FBoard.SGFToCoord(t);
      // 只记录真正下成功的着法, 否则着法历史会和棋盘不一致,
      // 外部引擎按历史复现时会错位
      if FBoard.Play(move) then
      begin
        SetLength(FMoves, Length(FMoves) + 1);
        FMoves[High(FMoves)] := move;
      end;
      i := j + 1;
    end
    else
      Inc(i);
  end;
  UpdateStatus;
  Fpb.Invalidate;
end;

procedure TGoForm.BtnSaveSGF(Sender: TObject);
var
  d: TSaveDialog;
  f: TFileStream;
  t: string;
  bytes: TBytes;
begin
  d := TSaveDialog.Create(Self);
  try
    d.Filter := 'SGF 棋谱 (*.sgf)|*.sgf';
    d.DefaultExt := 'sgf';
    if d.Execute then
    begin
      t := SaveSGFText;
      f := TFileStream.Create(d.FileName, fmCreate);
      try
        // 按字节写（t 是 UnicodeString，直接写 t[1] 会带上高位 0 字节）
        bytes := TEncoding.UTF8.GetBytes(t);
        if Length(bytes) > 0 then f.WriteBuffer(bytes[0], Length(bytes));
      finally
        f.Free;
      end;
    end;
  finally
    d.Free;
  end;
end;

procedure TGoForm.BtnLoadSGF(Sender: TObject);
var
  d: TOpenDialog;
  f: TFileStream;
  bytes: TBytes;
  t: string;
begin
  d := TOpenDialog.Create(Self);
  try
    d.Filter := 'SGF 棋谱 (*.sgf)|*.sgf';
    if d.Execute then
    begin
      f := TFileStream.Create(d.FileName, fmOpenRead);
      try
        SetLength(bytes, f.Size);
        if f.Size > 0 then f.ReadBuffer(bytes[0], f.Size);
      finally
        f.Free;
      end;
      t := TEncoding.UTF8.GetString(bytes);
      if (Length(t) > 0) and (t[1] = #$FEFF) then Delete(t, 1, 1);
      LoadSGFText(t);
    end;
  finally
    d.Free;
  end;
end;

end.
