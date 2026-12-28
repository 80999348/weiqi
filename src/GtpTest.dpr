program GtpTest;
{$APPTYPE CONSOLE}
{ 外部 GTP 引擎客户端测试: 模拟界面行为(每手全盘复现 + genmove) }
uses SysUtils, Windows, Classes, GoGtpClient, GoCore;

var
  exe, log, cl, r: string;
  e: TGtpEngine;
  b: TBoard;
  toks: TStringList;
  n, i: Integer;
  t0, t1: Double;
  p: TPoint;

function NowSec2: Double;
begin
  Result := GetTickCount / 1000.0;
end;

function ParseMove(const resp: string; bb: TBoard; out pp: TPoint): Boolean;
var
  u, s: string;
  idx: Integer;
begin
  Result := False;
  pp := PassMove;
  s := Trim(resp);
  u := '';
  idx := Length(s);
  while (idx > 0) and (s[idx] <= ' ') do Dec(idx);
  while (idx > 0) and (s[idx] > ' ') do
  begin
    u := s[idx] + u;
    Dec(idx);
  end;
  u := UpperCase(u);
  if (u = '') or (u = 'PASS') then Exit(True);
  if u = 'RESIGN' then
  begin
    pp := ResignMove;
    Exit(True);
  end;
  pp := bb.StrToCoord(u);
  Result := pp >= 0;
end;

begin
  exe := FindExternalEngine;
  if exe = '' then
  begin
    Writeln('未找到外部引擎');
    Halt(1);
  end;
  Writeln('引擎: ', exe);
  t0 := NowSec2;
  e := TGtpEngine.Create(exe);
  b := TBoard.Create(9, 6.5);
  toks := TStringList.Create;
  toks.Delimiter := ' ';
  toks.StrictDelimiter := True;
  log := '';
  try
    Writeln('name -> ', e.Cmd('name', 30000), '  加载用时 ', Format('%.1f', [NowSec2 - t0]), ' 秒');
    for n := 1 to 20 do
    begin
      t1 := NowSec2;
      e.Cmd('boardsize 9', 10000);
      e.Cmd('komi 6.5', 10000);
      e.Cmd('clear_board', 10000);
      toks.DelimitedText := log;
      for i := 0 to toks.Count - 1 do
      begin
        if toks[i] = '' then Continue;
        if (i mod 2) = 0 then cl := 'B' else cl := 'W';
        r := e.Cmd('play ' + cl + ' ' + toks[i], 10000);
        if e.LastError then Writeln('    !! play 被拒: ', cl, ' ', toks[i], ' -> ', r);
      end;
      e.Cmd('time_settings 0 3 1', 10000);
      if b.ToMove = BBlack then cl := 'B' else cl := 'W';
      r := e.Cmd('genmove ' + cl, 120000);
      if e.LastError then Writeln('    !! genmove 出错: ', r);
      Writeln(Format('第%2d手 %s -> [%s]  %.2f 秒', [n, cl, r, NowSec2 - t1]));
      if not ParseMove(r, b, p) then
      begin
        Writeln('    解析失败, 停止');
        Break;
      end;
      if p = PassMove then
      begin
        if log <> '' then log := log + ' ';
        log := log + 'pass';
      end
      else
      begin
        if log <> '' then log := log + ' ';
        log := log + b.CoordToStr(b.Pt(b.XOf(p), b.YOf(p)));
      end;
      if not b.Play(p) then
      begin
        Writeln('    本地落子失败: 引擎给了非法点 ', b.CoordToStr(b.Pt(b.XOf(p), b.YOf(p))));
        Break;
      end;
    end;
  finally
    toks.Free;
    b.Free;
    e.Free;
  end;
end.
