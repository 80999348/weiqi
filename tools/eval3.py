# -*- coding: utf-8 -*-
"""三种模式棋力评估: 9 路循环赛 (MCTS+RAVE / Pachi / KataGo OpenCL)

用法:
  cd bin/pachi
  python ../../tools/eval3.py <pair|all> <局数> <路数> <贴目> <秒> [线程数]

pair: 0=MCTS:Pachi  1=Pachi:KataGo  2=MCTS:KataGo
"""
import os, sys, time, shlex, subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from gomatch import Gtp

MODEL = 'g170e-b10c128-s1141046784-d204142634.bin.gz'

PAIRS = [('MCTS', 'Pachi'), ('Pachi', 'KataGo'), ('MCTS', 'KataGo')]


def engine(name, threads):
    if name == 'MCTS':
        return dict(cmd='../GoGTP.exe', init=['level 4000'])
    if name == 'Pachi':
        return dict(cmd='pachi.exe threads=%d' % threads, init=[])
    return dict(cmd=('katago_opencl.exe gtp -config katago.cfg -model ' + MODEL +
                     ' -override-config logToStderr=false,logAllGTPCommunication=false,'
                     'numSearchThreads=%d,maxVisits=1000000,maxPlayouts=1000000' % threads),
                init=[])


def ask_score(a, b):
    for e in (a, b):
        r = e.send('final_score')
        if r and not r.startswith('?'):
            return r
    return '?'


def play(cfgA, cfgB, size, komi, secs, swap):
    """swap=False: A 执黑; swap=True: A 执白"""
    a = Gtp(cfgA['cmd'], 'A')
    b = Gtp(cfgB['cmd'], 'B')
    try:
        for e, cfg in ((a, cfgA), (b, cfgB)):
            e.send('boardsize %d' % size)
            e.send('komi %.1f' % komi)
            for c in cfg['init']:
                e.send(c)
            e.send('time_settings 0 %s 1' % secs)
            e.send('clear_board')
        color = 'B'
        passes = 0
        n = 0
        while passes < 2 and n < 2 * size * size:
            e, other = (a, b) if ((color == 'B') != swap) else (b, a)
            mv = e.send('genmove ' + color)
            if not mv or mv.startswith('?'):
                return (None, n, 'dead:' + mv)
            if mv.lower() == 'resign':
                return (None, n, 'resign:' + e.label)
            passes = passes + 1 if mv.lower() == 'pass' else 0
            other.send('play %s %s' % (color, mv))
            color = 'W' if color == 'B' else 'B'
            n += 1
        sc = ask_score(a, b)
        return (sc, n, 'score')
    finally:
        a.close()
        b.close()


def run_pair(idx, games, size, komi, secs, threads):
    nameA, nameB = PAIRS[idx]
    cfgA, cfgB = engine(nameA, threads), engine(nameB, threads)
    wa = wb = 0
    print('=== %s vs %s  (%d 局, %d 路, 每手 %s 秒)' % (nameA, nameB, games, size, secs))
    sys.stdout.flush()
    for g in range(games):
        swap = (g % 2 == 1)
        t0 = time.time()
        sc, n, kind = play(cfgA, cfgB, size, komi, secs, swap)
        dt = time.time() - t0
        if sc is None or sc == '?':
            print('  第%d局 A执%s %s %d手 %.0fs' % (g + 1, '白' if swap else '黑', kind, n, dt))
            sys.stdout.flush()
            continue
        a_wins = sc.startswith('B+') if not swap else sc.startswith('W+')
        if a_wins:
            wa += 1
        else:
            wb += 1
        print('  第%d局 A执%s -> %s (%d手, %.0fs)  %s' % (
            g + 1, '白' if swap else '黑', sc, n, dt, 'A胜' if a_wins else 'B胜'))
        sys.stdout.flush()
    print('结果 %s %d : %d %s' % (nameA, wa, wb, nameB))
    sys.stdout.flush()


def main():
    pair = sys.argv[1] if len(sys.argv) > 1 else 'all'
    games = int(sys.argv[2]) if len(sys.argv) > 2 else 2
    size = int(sys.argv[3]) if len(sys.argv) > 3 else 9
    komi = float(sys.argv[4]) if len(sys.argv) > 4 else 6.5
    secs = sys.argv[5] if len(sys.argv) > 5 else '1'
    threads = int(sys.argv[6]) if len(sys.argv) > 6 else 4
    idxs = range(len(PAIRS)) if pair == 'all' else [int(pair)]
    for i in idxs:
        run_pair(i, games, size, komi, secs, threads)


if __name__ == '__main__':
    main()
