#!/usr/bin/env python3
"""GTP 引擎对战工具: python gomatch.py "<引擎1命令>" "<引擎2命令>" [局数] [路数] [贴目] [每手秒]
示例:
  python gomatch.py "bin/pachi/pachi.exe" "bin/GoGTP.exe" 2 9 6.5 1
"""
import subprocess, sys, os, time, shlex

COLS = 'ABCDEFGHJKLMNOPQRST'


class Gtp:
    def __init__(self, cmd, label):
        self.label = label
        argv = shlex.split(cmd)
        # Windows: CreateProcess 不会在 cwd 里找 exe, 必须给绝对路径
        if not os.path.isabs(argv[0]) and os.path.exists(argv[0]):
            argv[0] = os.path.abspath(argv[0])
        self.p = subprocess.Popen(argv, shell=False, cwd=os.getcwd(),
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL, text=True, bufsize=1,
                                  encoding='utf-8', errors='replace')
    def send(self, c, timeout=180):
        try:
            self.p.stdin.write(c + '\n'); self.p.stdin.flush()
        except Exception:
            return '?dead'
        t0 = time.time()
        while time.time() - t0 < timeout:
            line = self.p.stdout.readline()
            if line == '':
                return '?eof'
            line = line.rstrip('\r\n')
            if line[:1] in ('=', '?'):
                return line[1:].strip()
        return '?timeout'
    def close(self):
        try:
            self.p.stdin.write('quit\n'); self.p.stdin.flush()
        except Exception:
            pass
        try:
            self.p.wait(timeout=5)
        except Exception:
            self.p.kill()


def main():
    c1, c2 = sys.argv[1], sys.argv[2]
    games = int(sys.argv[3]) if len(sys.argv) > 3 else 2
    size = int(sys.argv[4]) if len(sys.argv) > 4 else 9
    komi = float(sys.argv[5]) if len(sys.argv) > 5 else 6.5
    secs = sys.argv[6] if len(sys.argv) > 6 else '1'

    wins = [0, 0]
    for g in range(games):
        e1black = (g % 2 == 0)
        e1 = Gtp(c1, 'A'); e2 = Gtp(c2, 'B')
        try:
            for e in (e1, e2):
                e.send('boardsize %d' % size)
                e.send('komi %.1f' % komi)
                e.send('time_settings 0 %s 1' % secs)
                e.send('clear_board')
            color = 'B'; passes = 0; n = 0; log = []
            while passes < 2 and n < 2 * size * size:
                e = e1 if ((color == 'B') == e1black) else e2
                mv = e.send('genmove ' + color)
                if mv.lower().startswith('resign'):
                    log.append('resign'); break
                if not mv:
                    mv = 'pass'
                log.append(mv)
                passes = passes + 1 if mv.lower() == 'pass' else 0
                other = e2 if e is e1 else e1
                other.send('play %s %s' % (color, mv))
                color = 'W' if color == 'B' else 'B'
                n += 1
            sc = e1.send('final_score')
            black_wins = sc.startswith('B+')
            a_wins = (black_wins == e1black)
            wins[0 if a_wins else 1] += 1
            print('第%d局 A执%s -> %s  (%d手)  %s' % (
                g + 1, '黑' if e1black else '白', sc, n, 'A胜' if a_wins else 'B胜'))
            print('   前12手:', ' '.join(log[:12]))
            sys.stdout.flush()
        finally:
            e1.close(); e2.close()
    print('结果: A %d : %d B' % (wins[0], wins[1]))


if __name__ == '__main__':
    main()
