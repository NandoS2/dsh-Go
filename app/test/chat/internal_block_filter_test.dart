// 内部块(计划、工具调用标记)在进入界面之前就被去掉。这里锁住过滤本身:
// 完整的块、流式中还没闭合的块、嵌套的块,以及代码块里的同名标记。

import 'package:dsh_app/ui/chat/render/internal_block_filter.dart';
import 'package:dsh_app/ui/chat/widgets/thinking_pill.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('stripInternalBlocks', () {
    test('drops a complete block and keeps the text around it', () {
      const raw = 'antes\n<freepi_plan>passo interno</freepi_plan>\ndepois';
      final out = stripInternalBlocks(raw);
      expect(out, isNot(contains('freepi_plan')));
      expect(out, isNot(contains('passo interno')));
      expect(out, contains('antes'));
      expect(out, contains('depois'));
    });

    test('drops tool wrappers', () {
      const raw = 'vou rodar\n<bash>ls -la</bash>\ne pronto';
      final out = stripInternalBlocks(raw);
      expect(out, isNot(contains('<bash>')));
      expect(out, isNot(contains('ls -la')));
      expect(out, contains('vou rodar'));
      expect(out, contains('e pronto'));
    });

    test('hides an unfinished block to the end while streaming', () {
      const raw = 'pensando\n<bash>git status --short';
      final out = stripInternalBlocks(raw);
      expect(out, isNot(contains('bash')));
      expect(out, isNot(contains('git status')));
      expect(out, contains('pensando'));
    });

    test('an unfinished block stops at the next fence and keeps the code', () {
      const raw = 'antes\n<tool_call>chamada\n';
      final out = stripInternalBlocks(raw);
      expect(out, isNot(contains('tool_call')));
      expect(out, isNot(contains('chamada')));
      expect(out, contains('ls'));
    });

    test('nested wrappers go with the outer block', () {
      const raw = '<tool_call><parameter>nome</parameter></tool_call>fim';
      final out = stripInternalBlocks(raw);
      expect(out, isNot(contains('parameter')));
      expect(out, isNot(contains('nome')));
      expect(out, contains('fim'));
    });

    test('the same markup inside a code fence is left alone', () {
      const raw = 'exemplo:\n';
      expect(stripInternalBlocks(raw), contains('<bash>eco</bash>'));
    });

    test('plain text passes through unchanged', () {
      const raw = 'nada de especial aqui';
      expect(stripInternalBlocks(raw), raw);
    });
  });

  group('thinkingPreview', () {
    test('a filtered reply previews its first visible line', () {
      const raw = '<freepi_plan>segredo</freepi_plan>primeira linha visível\nsegunda';
      expect(thinkingPreview(stripInternalBlocks(raw)), 'primeira linha visível');
    });
  });
}
