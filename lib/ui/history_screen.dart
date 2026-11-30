import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart';
import '../domain/grading_engine.dart';
import 'widgets.dart';

class HistoryScreen extends StatefulWidget {
  final AppController controller;
  final VoidCallback onOpen;
  const HistoryScreen({
    required this.controller,
    required this.onOpen,
    super.key,
  });
  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final records = c.results
        .where(
          (r) => '${r.exam} ${r.student}'.toLowerCase().contains(
            query.toLowerCase(),
          ),
        )
        .toList();
    return Column(
      children: [
        const PageHeading('HISTORY', '채점 기록', '시험지와 학생별 결과를 모아 확인하세요.'),
        Panel(
          child: Column(
            children: [
              TextField(
                decoration: const InputDecoration(
                  labelText: '시험지 또는 학생 검색',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (s) => setState(() => query = s),
              ),
              const SizedBox(height: 20),
              if (records.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Text('저장된 결과가 없습니다.'),
                )
              else
                ...records.map(
                  (r) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${r.student} · ${r.exam}'),
                    subtitle: Text(
                      '${r.score.toStringAsFixed(0)}점 · 오답 ${r.items.length - r.correctCount}개 / ${r.date.toLocal().toString().substring(0, 16)}',
                    ),
                    trailing: OutlinedButton(
                      onPressed: () {
                        c.current = r;
                        widget.onOpen();
                      },
                      child: const Text('결과 보기'),
                    ),
                  ),
                ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  OutlinedButton(
                    onPressed: records.isEmpty
                        ? null
                        : () => c.run('CSV 파일 저장 중', () async {
                            await FilePicker.saveFile(
                              dialogTitle: '채점 결과 CSV 저장',
                              fileName: 'wordmark-results.csv',
                              mimeType: 'text/csv',
                              bytes: Uint8List.fromList(
                                utf8.encode(resultsCsv(records)),
                              ),
                            );
                          }),
                    child: const Text('검색 결과 CSV 저장'),
                  ),
                  OutlinedButton(
                    onPressed: records.isEmpty
                        ? null
                        : () async {
                            await Clipboard.setData(
                              ClipboardData(text: resultsCsv(records)),
                            );
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('CSV를 복사했습니다.')),
                              );
                            }
                          },
                    child: const Text('CSV 복사'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
