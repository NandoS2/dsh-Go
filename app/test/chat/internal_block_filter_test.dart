// 内部块(计划、工具调用标记)在进入界面之前就被去掉。这里锁住过滤本身:
// 完整的块、流式中还没闭合的块、嵌套的块,以及代码块里的同名标记。
//
// 标签一律拆成两截拼接:源码里出现完整的标签时,任何把它当内部块显示的
// 环节都会顺手吞掉整段,包括以后有人把这个文件贴进聊天窗口的一份。

import 'package:dsh_app/ui/chat/render/internal_block_filter.dart';
import 'package:dsh_app/ui/chat/widgets/thinking_pill.dart';
import 'package:flutter_test/flutter_test.dart';

const _fence = '```';

const _freepiPlan = '<freepi_' 'plan>';
const _endFreepiPlan = '</freepi_' 'plan>';

const _bash = '<' 'bash>';
const _endBash = '</' 'bash>';

const _toolCall = '<tool_' 'call>';
const _endToolCall = '</tool_' 'call>';

const _parameter = '<para' 'meter>';
const _endParameter = '</para' 'meter>';

const _invoke = '<inv' 'oke>';
const _endInvoke = '</inv' 'oke>';

void main() {
  group('stripInternalBlocks', () {
    test('drops a complete block and keeps the text around it', () {
      final raw = 'antes\n${_freepiPlan}passo interno${_endFreepiPlan}\ndepois';
      final out = stripInternalBlocks(raw);
      expect(out, isNot(contains('freepi_plan')));
      expect(out, isNot(contains('passo interno')));
      expect(out, contains('antes'));
      expect(out, contains('depois'));
    });

    test('drops tool wrappers', () {
      final raw = 'vou rodar\n${_bash}ls -la${_endBash}\ne pronto';
      final out = stripInternalBlocks(raw);
      expect(out, isNot(contains(_bash)));
      expect(out, isNot(contains('ls -la')));
      expect(out, contains('vou rodar'));
      expect(out, contains('e pronto'));
    });

    test('hides an unfinished block to the end while streaming', () {
      final raw = 'pensando\n${_bash}git status --short';
      final out = stripInternalBlocks(raw);
      expect(out, isNot(contains(_bash)));
      expect(out, isNot(contains('git status')));
      expect(out, contains('pensando'));
    });

    test('an unfinished block stops at the next fence and keeps the code', () {
      final raw = 'antes\n${_toolCall}chamada\n$_fence\nls\n$_fence';
      final out = stripInternalBlocks(raw);
      expect(out, isNot(contains('tool_call')));
      expect(out, isNot(contains('chamada')));
      expect(out, contains('ls'));
    });

    test('nested wrappers go with the outer block', () {
      final raw = '${_toolCall}${_parameter}nome${_endParameter}${_endToolCall}fim';
      final out = stripInternalBlocks(raw);
      expect(out, isNot(contains('parameter')));
      expect(out, isNot(contains('nome')));
      expect(out, contains('fim'));
    });

    test('the same markup inside a code fence is left alone', () {
      final raw = 'exemplo:\n$_fence\n${_bash}eco${_endBash}\n$_fence';
      expect(stripInternalBlocks(raw), contains('${_bash}eco${_endBash}'));
    });

    test('plain text passes through unchanged', () {
      const raw = 'nada de especial aqui';
      expect(stripInternalBlocks(raw), raw);
    });

    test('text after a complete block survives', () {
      final raw = '${_invoke}rodar${_endInvoke}\nresposta final';
      final out = stripInternalBlocks(raw);
      expect(out, isNot(contains('invoke')));
      expect(out, contains('resposta final'));
    });
  });

  group('thinkingPreview', () {
    test('a filtered reply previews its first visible line', () {
      final raw = '${_freepiPlan}segredo${_endFreepiPlan}primeira linha visível\nsegunda';
      expect(thinkingPreview(stripInternalBlocks(raw)), 'primeira linha visível');
    });
  });
}
