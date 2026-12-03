import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../domain/models.dart';
import 'widgets.dart';

class ResultScreen extends StatefulWidget {
  final AppController controller;
  final VoidCallback onNext;
  const ResultScreen({
    required this.controller,
    required this.onNext,
    super.key,
  });
  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  final selected = <int>{};
  GradeResult? previous;
  String? activeId;
  Future<void> correct() async {
    final c = widget.controller;
    final before = c.current!;
    final updated = before.withItems(
      before.items
          .map((i) => selected.contains(i.index) ? i.corrected(true) : i)
          .toList(),
    );
    final ok = await c.run('수정 저장 중', () async {
      await c.saveResult(updated);
      return true;
    });
    if (ok == true && mounted) {
      setState(() {
        previous = before;
        selected.clear();
      });
    }
  }

  Future<void> undo() async {
    final ok = await widget.controller.run('수정 취소 중', () async {
      await widget.controller.saveResult(previous!);
      return true;
    });
    if (ok == true && mounted) setState(() => previous = null);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller, r = c.current;
    if (r == null) {
      return const Panel(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('채점 결과가 없습니다. 학생 답안지를 채점하거나 이력에서 결과를 선택하세요.'),
        ),
      );
    }
    if (activeId != r.id) {
      activeId = r.id;
      selected.clear();
      previous = null;
    }
    final wrong = r.items.where((i) => !i.correct).toList(),
        uncertain = wrong.where((i) => i.uncertainty != null).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHeading(
          'GRADING / RESULT',
          '틀린 문제만, 한눈에.',
          '${r.exam} / ${r.student}',
          action: FilledButton(
            onPressed: widget.onNext,
            child: const Text('다음 학생 채점'),
          ),
        ),
        LayoutBuilder(
          builder: (_, size) {
            final values = [
              ('현재 점수 / 100점', r.score.toStringAsFixed(0)),
              ('O 정답', '${r.correctCount}'),
              ('X 오답', '${wrong.length}'),
              ('오답 중 판독 불확실', '$uncertain'),
            ];
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: values
                  .map(
                    (v) => SizedBox(
                      width:
                          (size.maxWidth - (size.maxWidth < 650 ? 12 : 36)) /
                          (size.maxWidth < 650 ? 2 : 4),
                      child: Panel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(v.$1, style: const TextStyle(fontSize: 12)),
                            const SizedBox(height: 14),
                            Text(v.$2, style: const TextStyle(fontSize: 32)),
                          ],
                        ),
                      ),
                    ),
                  )
                  .toList(),
            );
          },
        ),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 18,
                runSpacing: 8,
                children: [
                  Text(
                    '틀린 문항 ${wrong.length}개',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const Chip(label: Text('애매한 답도 X로 집계')),
                ],
              ),
              const SizedBox(height: 24),
              if (wrong.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('모든 문항이 정답입니다.'),
                )
              else
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: wrong
                      .map(
                        (i) => Semantics(
                          label:
                              '${i.index}번 오답${i.uncertainty != null ? ', 판독 불확실' : ''}',
                          selected: selected.contains(i.index),
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              backgroundColor: selected.contains(i.index)
                                  ? const Color(0xffe8f0e3)
                                  : const Color(0xfffffaf7),
                              padding: const EdgeInsets.all(16),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              side: BorderSide(
                                color: selected.contains(i.index)
                                    ? green
                                    : const Color(0xffe4d4cb),
                              ),
                            ),
                            onPressed: () => setState(
                              () => selected.contains(i.index)
                                  ? selected.remove(i.index)
                                  : selected.add(i.index),
                            ),
                            child: SizedBox(
                              width: 88,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'X',
                                    style: TextStyle(color: Color(0xffad5547)),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    '${i.index}번',
                                    style: const TextStyle(fontSize: 28),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    i.uncertainty != null ? '판독 불확실' : '오답',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xff976422),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
              const SizedBox(height: 24),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xfff6f3e9),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  '판독이 애매하거나 누락된 답은 일단 오답으로 처리했습니다. 별도 검수 없이 저장할 수 있습니다.',
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    selected.isEmpty
                        ? '번호를 선택하면 정답으로 수정할 수 있습니다.'
                        : '${selected.length}개 선택됨',
                  ),
                  OutlinedButton(
                    onPressed: previous == null ? null : undo,
                    child: const Text('수정 취소'),
                  ),
                  OutlinedButton(
                    onPressed: selected.isEmpty ? null : correct,
                    child: const Text('선택 문항을 정답으로'),
                  ),
                ],
              ),
            ],
          ),
        ),
        Panel(
          child: Wrap(
            spacing: 24,
            runSpacing: 16,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('문항을 자르지 않고 답안지 전체를 확인합니다.'),
              OutlinedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => OriginalViewer(r.imagePaths),
                ),
                child: Text(
                  r.imagePaths.length > 1
                      ? '전체 원본 보기 (${r.imagePaths.length}장)'
                      : '전체 원본 보기',
                ),
              ),
            ],
          ),
        ),
        Wrap(
          spacing: 18,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '정답 ${r.correctCount}개 · 오답 ${wrong.length}개 / 전체 ${r.items.length}문항',
            ),
            FilledButton(
              onPressed: () async {
                final ok = await c.run('결과 저장 중', () async {
                  await c.saveResult(r);
                  return true;
                });
                if (ok == true && context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('결과를 저장했습니다.')));
                }
              },
              child: const Text('결과 저장'),
            ),
          ],
        ),
      ],
    );
  }
}
