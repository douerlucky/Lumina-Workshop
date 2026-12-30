"""第 1 关 swan_lake：FMM 切词歧义、拼音上下文消歧与 HMM 分词（离线）。"""

import unittest

from errors import BadRequestError
from stages.swan_lake import parser as swan
from stages.swan_lake.bigram_lm import SWAN_LAKE_CORPUS, BigramLM
from stages.swan_lake.bimm import BiMM
from stages.swan_lake.bmm import BMM
from stages.swan_lake.fmm import FMM
from stages.swan_lake.hmm import DEFAULT_BIGRAM_WITH_ORCHID, DEFAULT_UNIGRAM_PRIOR, HMMDecoder
from stages.swan_lake.viterbi_hmm import TRAIN_CORPUS, ViterbiHMM


class FmmTests(unittest.TestCase):
    def test_greedy_ambiguity(self):
        fmm = FMM(["天鹅", "白天", "白色", "研究", "研究生", "生命", "起源"])
        self.assertEqual(fmm.process("白天鹅"), ["白天", "鹅"])
        # 经典交集歧义：词典同时有「研究」和「研究生」时，FMM 贪心切成 研究生|命|起源
        self.assertEqual(fmm.process("研究生命起源"), ["研究生", "命", "起源"])
        self.assertEqual(fmm.process("研究生"), ["研究生"])

    def test_without_longer_entry_greedy_cuts_research_life(self):
        fmm = FMM(["天鹅", "白天", "白色", "研究", "生命", "起源"])
        self.assertEqual(fmm.process("研究生命起源"), ["研究", "生命", "起源"])

    def test_oov_falls_back_to_single_chars(self):
        fmm = FMM(["天鹅", "白天"])
        self.assertEqual(fmm.process("露米娜天鹅"), ["露", "米", "娜", "天鹅"])


class BmmAndBimmTests(unittest.TestCase):
    def test_bmm_and_bimm_resolve_greedy_ambiguity(self):
        vocab = ["呼唤", "天鹅", "白天", "白色", "研究", "研究生", "生命", "起源", "乒乓球", "乒乓球拍", "拍卖", "完了"]
        bmm = BMM(vocab)
        bimm = BiMM(vocab)
        self.assertEqual(bmm.process("呼唤白天鹅"), ["呼唤", "白", "天鹅"])
        self.assertEqual(bmm.process("研究生命起源"), ["研究", "生命", "起源"])
        self.assertEqual(bimm.process("研究生命起源"), ["研究", "生命", "起源"])
        self.assertEqual(bimm.process("乒乓球拍卖完了"), ["乒乓球", "拍卖", "完了"])


class BigramLmTests(unittest.TestCase):
    def test_add_alpha_smoothing_and_perplexity(self):
        lm = BigramLM(alpha=0.5)
        lm.fit(SWAN_LAKE_CORPUS)
        self.assertGreater(lm.unigram_prob("胶水"), lm.unigram_prob("浇水"))
        self.assertGreater(lm.prob("浇水", "兰花"), lm.prob("胶水", "兰花"))
        # 未共现词对经平滑后概率仍严格大于 0
        self.assertGreater(lm.prob("胶水", "兰花"), 0.0)
        ppl_good = lm.perplexity(["给", "兰花", "浇水"])
        ppl_bad = lm.perplexity(["给", "兰花", "胶水"])
        self.assertLess(ppl_good, ppl_bad)


class ViterbiHmmTests(unittest.TestCase):
    def test_viterbi_hmm_segments_ambiguity_oov_and_edge_cases(self):
        hmm = ViterbiHMM(alpha=0.5)
        hmm.fit(TRAIN_CORPUS)
        self.assertEqual(hmm.process(""), [])
        self.assertEqual(hmm.viterbi_decode("鹅"), ["S"])
        self.assertEqual(hmm.process("鹅"), ["鹅"])
        self.assertEqual(hmm.process("呼唤白天鹅"), ["呼唤", "白天鹅"])
        self.assertEqual(hmm.process("研究生命起源"), ["研究", "生命", "起源"])
        self.assertEqual(hmm.process("露米娜唤醒天鹅湖"), ["露米娜", "唤醒", "天鹅湖"])


class PinyinDisambiguationTests(unittest.TestCase):
    def test_with_orchid_context_prefers_watering(self):
        decoded, note = swan._decode_pinyin("给兰花 jiao shui")
        expected_p = f"P(浇水|兰花)={DEFAULT_BIGRAM_WITH_ORCHID['浇水']:.2f}"
        self.assertEqual(decoded, "给兰花 浇水")
        self.assertGreater(DEFAULT_BIGRAM_WITH_ORCHID["浇水"], 0.90)
        self.assertIn(expected_p, note)
        self.assertIn("浇水", note)

    def test_without_context_prior_prefers_glue(self):
        decoded, note = swan._decode_pinyin("给 jiao shui")
        expected_p = f"P(胶水)={DEFAULT_UNIGRAM_PRIOR['胶水']:.2f}"
        self.assertEqual(decoded, "给 胶水")
        self.assertGreater(DEFAULT_UNIGRAM_PRIOR["胶水"], DEFAULT_UNIGRAM_PRIOR["浇水"])
        self.assertIn("无上下文先验", note)
        self.assertIn(expected_p, note)
        self.assertIn("胶水", note)

    def test_no_pinyin_leaves_text_untouched(self):
        decoded, note = swan._decode_pinyin("拉开石门把手")
        self.assertEqual(decoded, "拉开石门把手")
        self.assertEqual(note, "")

    def test_pinyin_pattern_is_case_and_space_insensitive(self):
        decoded, note = swan._decode_pinyin("给兰花 JIAO  SHUI")
        self.assertIn("浇水", decoded)
        self.assertTrue(note)


class HmmDecoderTests(unittest.TestCase):
    def test_process_decodes_and_tokenizes_with_context(self):
        decoder: HMMDecoder = HMMDecoder()
        tokens, note = decoder.process("给兰花jiao shui拉开石门把手")
        self.assertIn("兰花", tokens)
        self.assertIn("浇水", tokens)
        self.assertIn("把手", tokens)
        self.assertIn("拼音消歧", note)

    def test_process_without_pinyin_returns_empty_note(self):
        decoder: HMMDecoder = HMMDecoder()
        tokens, note = decoder.process("拉开石门把手")
        self.assertIn("石门", tokens)
        self.assertIn("把手", tokens)
        self.assertEqual(note, "")

    def test_custom_prior_does_not_mutate_defaults(self):
        custom: HMMDecoder = HMMDecoder(unigram_prior={"胶水": 0.2, "浇水": 0.8})
        decoded, _ = custom.decode_pinyin("给 jiao shui")
        self.assertEqual(decoded, "给 浇水")
        default_decoder: HMMDecoder = HMMDecoder()
        default_decoded, _ = default_decoder.decode_pinyin("给 jiao shui")
        self.assertEqual(default_decoded, "给 胶水")


class SwanHandleTests(unittest.TestCase):
    def test_fmm_day_goose_mishap(self):
        result = swan.handle("呼唤白天鹅", {"mode": "fmm"})
        self.assertEqual(result["mode"], "fmm")
        self.assertEqual(result["tokens"], ["呼唤", "白天", "鹅"])
        self.assertEqual(result["actions"], ["day_goose"])
        self.assertEqual(result["decode_note"], "")

    def test_fmm_white_swan_success(self):
        result = swan.handle("呼唤白色的天鹅", {"mode": "fmm"})
        self.assertEqual(result["tokens"], ["呼唤", "白色", "的", "天鹅"])
        self.assertEqual(result["actions"], ["cross"])

    def test_fmm_day_goose_with_crossing(self):
        result = swan.handle("召唤白天鹅渡湖", {"mode": "fmm"})
        self.assertEqual(result["tokens"], ["召唤", "白天", "鹅", "渡湖"])
        self.assertEqual(result["actions"], ["day_goose"])

    def test_default_mode_is_fmm(self):
        self.assertEqual(swan.handle("呼唤白天鹅")["actions"], ["day_goose"])
        self.assertEqual(swan.handle("呼唤白天鹅", None)["mode"], "fmm")

    def test_hmm_orchid_watering_and_door_handle(self):
        result = swan.handle("给兰花jiao shui拉开石门把手", {"mode": "hmm"})
        self.assertEqual(result["mode"], "hmm")
        self.assertIn("浇水", result["tokens"])
        self.assertIn("兰花", result["tokens"])
        self.assertEqual(result["actions"], ["handle", "water"])
        self.assertIn("拼音消歧", result["decode_note"])

    def test_hmm_no_context_pours_glue(self):
        result = swan.handle("给 jiao shui", {"mode": "hmm"})
        self.assertIn("胶水", result["tokens"])
        self.assertEqual(result["actions"], ["glue"])
        self.assertIn("无上下文先验", result["decode_note"])

    def test_hmm_handle_only(self):
        result = swan.handle("拉开石门把手", {"mode": "hmm"})
        self.assertEqual(result["actions"], ["handle"])
        self.assertEqual(result["decode_note"], "")

    def test_hmm_without_door_words_has_no_handle(self):
        result = swan.handle("给兰花 jiao shui", {"mode": "hmm"})
        self.assertEqual(result["actions"], ["water"])

    def test_north_tiles_allow_abbreviated_door_commands(self):
        for text in ("开门", "拉门", "拉石门", "拉门把手", "把门拉开", "门把手拉开"):
            with self.subTest(text=text):
                self.assertEqual(swan.handle(text, {"mode": "hmm"})["actions"], ["handle"])
        self.assertEqual(swan.handle("兰花jiao shui开门", {"mode": "hmm"})["actions"], ["handle", "water"])
        for text in ("石门", "门把手", "拉开", "兰花开"):
            self.assertEqual(swan.handle(text, {"mode": "hmm"})["actions"], [])

    def test_invalid_mode_is_rejected(self):
        for mode in ("other", "", "FMM", 1, None, ["fmm"]):
            with self.subTest(mode=mode):
                with self.assertRaises(BadRequestError) as ctx:
                    swan.handle("给兰花 jiao shui", {"mode": mode})
                self.assertEqual(str(ctx.exception), "mode 只能是 fmm 或 hmm。")

    def test_non_dict_data_defaults_to_fmm(self):
        for data in (None, {}, ["not", "dict"]):
            with self.subTest(data=data):
                result = swan.handle("呼唤白天鹅", data)
                self.assertEqual(result["mode"], "fmm")
                self.assertEqual(result["actions"], ["day_goose"])

    def test_instruction_length_limit(self):
        with self.assertRaises(BadRequestError) as ctx:
            swan.handle("鹅" * 201, {"mode": "fmm"})
        self.assertEqual(str(ctx.exception), "指令过长，最多 200 字。")

        result = swan.handle("鹅" * 200, {"mode": "fmm"})
        self.assertEqual(result["mode"], "fmm")


if __name__ == "__main__":
    unittest.main()
