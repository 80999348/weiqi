program GoGTP;
{ MicroGo GTP 引擎 - 可接入 Sabaki / GoGui / Lizzie / Quarry }
{$APPTYPE CONSOLE}
uses
  SysUtils, Classes, GoCore, GoUtil, GoEngine;

var
  Board: TBoard;
  Engine: TMctsEngine;
  Cfg: TEngineConfig;
  LastGenColor: Byte;
  LastGenMove: Integer;
  HaveGen: Boolean;

procedure Log(const s: string);
begin
  // GTP 日志写 stderr, 不影响协议
  WriteLn(ErrOutput, s);
end;

function MoveToGTP(p: Integer): string;
begin
  if p = PassMove then Result := 'pass'
  else if p = ResignMove then Result := 'resign'
  else if p < 0 then Result := 'pass'
  else Result := Board.CoordToStr(p);
end;

function ParseVertex(const s: string): Integer;
var
  t: string;
begin
  t := UpperCase(Trim(s));
  if (t = 'PASS') or (t = 'RESIGN') then Exit(PassMove);
  Result := Board.StrToCoord(t);
end;

function CmdPlay(args: TStringList): string;
var
  c: Byte;
  p: Integer;
begin
  Result := '';
  if args.Count < 2 then Exit('syntax error');
  if UpperCase(args[0]) = 'B' then c := BBlack
  else if UpperCase(args[0]) = 'W' then c := BWhite
  else Exit('invalid color');
  Board.ForceToMove(c);
  p := ParseVertex(args[1]);
  if p = PassMove then
  begin
    Board.Play(PassMove);
    Engine.Advance(PassMove);
    Exit;
  end;
  if p < 0 then Exit('invalid vertex');
  if not Board.Play(p) then Exit('illegal move');
  Engine.Advance(p);
end;

function CmdGenMove(args: TStringList): string;
var
  c: Byte;
  p: Integer;
begin
  if args.Count < 1 then Exit('syntax error');
  if UpperCase(args[0]) = 'B' then c := BBlack
  else if UpperCase(args[0]) = 'W' then c := BWhite
  else Exit('invalid color');
  Board.ForceToMove(c);
  p := Engine.GenMove;
  LastGenColor := c;
  LastGenMove := p;
  HaveGen := True;
  if p = ResignMove then Exit('resign');
  Board.Play(p);
  Engine.Advance(p);
  Result := MoveToGTP(p);
end;

function CmdUndo: string;
begin
  if not Board.UndoAvailable then Exit('cannot undo');
  Board.Undo;
  Engine.ResetTree;
  Result := '';
end;

function CmdFinalScore: string;
var
  b, w: Integer;
  d: Double;
begin
  d := Board.Score(b, w);
  if d > 0 then Result := Format('B+%.1f', [d])
  else if d < 0 then Result := Format('W+%.1f', [-d])
  else Result := '0';
end;

procedure SplitCmd(const line: string; out id, cmd: string; args: TStringList);
var
  i, j: Integer;
  t, rest: string;
begin
  args.Clear;
  id := '';
  rest := Trim(line);
  i := 1;
  while (i <= Length(rest)) and (rest[i] <> ' ') do Inc(i);
  t := Copy(rest, 1, i - 1);
  if (t <> '') and (t[1] in ['0'..'9']) then
  begin
    id := t;
    rest := Trim(Copy(rest, i, MaxInt));
  end;
  i := 1;
  while (i <= Length(rest)) and (rest[i] <> ' ') do Inc(i);
  cmd := Copy(rest, 1, i - 1);
  rest := Trim(Copy(rest, i, MaxInt));
  // 简单分词: 支持 "play B D4" 这类
  while rest <> '' do
  begin
    i := 1;
    while (i <= Length(rest)) and (rest[i] <> ' ') do Inc(i);
    args.Add(Copy(rest, 1, i - 1));
    rest := Trim(Copy(rest, i, MaxInt));
  end;
end;

var
  line, id, cmd, res: string;
  n: Integer;
  args: TStringList;
  ok: Boolean;
begin
  Cfg := DefaultConfig;
  Cfg.Sims := 8000;
  Cfg.TimeLimitMs := 0;
  Cfg.Seed := Random(MaxInt);
  Board := TBoard.Create(19, 7.5);
  Engine := TMctsEngine.Create(Board, Cfg);
  args := TStringList.Create;
  HaveGen := False;
  try
    while not Eof(Input) do
    begin
      ReadLn(line);
      line := Trim(line);
      if line = '' then Continue;
      if line[1] = '#' then Continue;
      SplitCmd(line, id, cmd, args);
      cmd := LowerCase(cmd);
      res := '';
      ok := True;
      if cmd = 'protocol_version' then res := '2'
      else if cmd = 'name' then res := 'MicroGo Delphi'
      else if cmd = 'version' then res := '1.0'
      else if cmd = 'list_commands' then
      begin
        res := 'protocol_version'#10'name'#10'version'#10'known_command'#10'list_commands'#10+
          'boardsize'#10'clear_board'#10'komi'#10'play'#10'genmove'#10'undo'#10'showboard'#10+
          'final_score'#10'quit'#10'time_left'#10'time_settings'#10'kgs-time_settings'#10+
          'fixed_handicap'#10'place_free_handicap'#10'reg_genmove'#10'level'#10'set_level';
      end
      else if cmd = 'known_command' then
      begin
        if args.Count > 0 then
        begin
          if Pos(LowerCase(args[0]), ' protocol_version name version known_command list_commands boardsize clear_board komi play genmove undo showboard final_score quit time_left time_settings kgs-time_settings fixed_handicap place_free_handicap ') > 0
          then res := 'true' else res := 'false';
        end
        else res := 'false';
      end
      else if cmd = 'boardsize' then
      begin
        if (args.Count > 0) and (StrToIntDef(args[0], 0) in [2..19]) then
        begin
          Board.Free; Engine.Free;
          Board := TBoard.Create(StrToInt(args[0]), Board.Komi);
          Engine := TMctsEngine.Create(Board, Cfg);
        end
        else begin ok := False; res := 'unacceptable size'; end;
      end
      else if cmd = 'clear_board' then
      begin
        Board.Reset;
        Engine.ResetTree;
        HaveGen := False;
      end
      else if cmd = 'komi' then
      begin
        if args.Count > 0 then Board.Komi := StrToFloatDef(args[0], Board.Komi)
        else begin ok := False; res := 'syntax error'; end;
      end
      else if cmd = 'play' then res := CmdPlay(args)
      else if cmd = 'genmove' then res := CmdGenMove(args)
      else if cmd = 'reg_genmove' then res := CmdGenMove(args)
      else if cmd = 'undo' then res := CmdUndo
      else if cmd = 'showboard' then res := #10 + Board.BoardString
      else if cmd = 'final_score' then res := CmdFinalScore
      else if cmd = 'time_left' then res := ''
      else if cmd = 'time_settings' then res := ''
      else if cmd = 'kgs-time_settings' then res := ''
      else if (cmd = 'level') or (cmd = 'set_level') then
      begin
        // 真正生效: 设置每手模拟次数
        // args 里只有参数本身(args[0] 就是那个数字), 没有命令名
        if args.Count > 0 then n := StrToIntDef(args[0], 0) else n := 0;
        if (n < 100) or (n > 4000000) then res := 'bad level'
        else
        begin
          Cfg.Sims := n;
          Engine.Config := Cfg;
          res := '';
        end;
      end
      else if cmd = 'quit' then Break
      else begin ok := False; res := 'unknown command'; end;
      if id <> '' then id := id + ' ';
      if ok then WriteLn(id, '= ', StringReplace(res, #10, ' ', [rfReplaceAll]))
      else WriteLn(id, '? ', res);
      Flush(Output);
    end;
  finally
    args.Free;
    Engine.Free;
    Board.Free;
  end;
end.
