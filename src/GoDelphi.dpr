program GoDelphi;
{ MicroGo - Delphi 围棋程序 (MCTS + RAVE + 模式启发) }
uses
  Vcl.Forms,
  GoForm in 'GoForm.pas';
begin
  Application.Initialize;
  Application.Title := 'MicroGo';
  Application.CreateForm(TGoForm, MainForm);
  Application.Run;
end.
