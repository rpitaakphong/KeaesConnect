import type { AnswerPart, MultiChoiceQuestion, MultiTextQuestion, QuestionBase, SingleChoiceQuestion, TestDefinition, TestQuestion, TextQuestion } from "@/features/tests/lib/types";

type Field = { label: string; accepted: string[]; options?: string[]; exact?: boolean };

const option = (word: string) => ({ value: word, label: word });
const part = (id: string, accepted: string[], normalizer: AnswerPart["normalizer"] = "englishText"): AnswerPart => (
  { id, accepted, points: 1, normalizer }
);

export function field(label: string, correct: string | string[], options?: string[], exact = false): Field {
  return { label, accepted: typeof correct === "string" ? [correct] : correct, options, exact };
}

export function selectWord(label: string, sentence: string, correct: string | string[]): Field {
  return field(label, correct, [...new Set(sentence.match(/[\p{L}]+(?:[’'][\p{L}]+)*/gu) ?? [])]);
}

function builders(year: 5 | 6, paper: "pre" | "post") {
  function base(number: number, prompt: string, points = 1): QuestionBase {
    return { id: `ks2-y${year}-eng-${paper}-q${number}`, number, prompt, points };
  }

  function text(number: number, prompt: string, correct: string | string[], exact = false): TextQuestion {
    const accepted = typeof correct === "string" ? [correct] : correct;
    return {
      ...base(number, prompt), type: "text", placeholder: "Type your answer",
      grading: { mode: "auto", display: accepted[0], parts: [part("answer", accepted, exact ? "englishExact" : "englishText")] },
    };
  }

  function single(number: number, prompt: string, options: string[], correct: string | string[]): SingleChoiceQuestion {
    const accepted = typeof correct === "string" ? [correct] : correct;
    return {
      ...base(number, prompt), type: "singleChoice", choices: options.map(option),
      grading: { mode: "auto", display: accepted.join(" / "), parts: [part("answer", accepted)] },
    };
  }

  function multi(number: number, prompt: string, fields: Field[]): MultiTextQuestion {
    return {
      ...base(number, prompt, fields.length), type: "multiText", compact: true,
      fields: fields.map(({ label, options }, index) => ({
        id: `blank${index + 1}`, label,
        ...(options ? { options: options.map(option), control: "select" as const } : {}),
      })),
      grading: {
        mode: "auto", display: fields.map(({ accepted }) => accepted[0]).join(" / "),
        parts: fields.map(({ accepted, exact }, index) => part(`blank${index + 1}`, accepted, exact ? "englishExact" : "englishText")),
      },
    };
  }

  function selectAll(number: number, prompt: string, options: string[], correct: string[]): MultiChoiceQuestion {
    return {
      ...base(number, prompt), type: "multiChoice", choices: options.map(option),
      grading: { mode: "auto", display: correct.join(" / "), parts: [part("selected", correct, "set")] },
    };
  }

  return { text, single, multi, selectAll };
}

export function defineUpperKs2(
  year: 5 | 6,
  paper: "pre" | "post",
  build: (question: ReturnType<typeof builders>) => TestQuestion[],
): TestDefinition {
  const questions = build(builders(year, paper));
  const sections = year === 5
    ? [
      { title: "Word building and homophones", start: 0, end: 5 },
      { title: "Text types, genres, facts and opinions", start: 5, end: 10 },
      { title: "Prefixes, spelling and word choice", start: 10, end: 14 },
      { title: "Grammar and punctuation", start: 14, end: 20 },
    ]
    : [
      { title: "Vocabulary and word building", start: 0, end: 5 },
      { title: "Poetry, text types and homophones", start: 5, end: 10 },
      { title: "Spelling and grammar", start: 10, end: 15 },
      { title: "Grammar and punctuation", start: 15, end: 20 },
    ];

  return {
    id: `ks2-year-${year}-english-${paper}-test`,
    title: `KS2 Year ${year} English ${paper === "pre" ? "Pre" : "Post"}-Test`,
    subject: "English",
    level: `Key Stage 2 · Year ${year}`,
    status: "draft",
    durationMinutes: 30,
    suggestedTimer: true,
    resultMode: "scoreWithCorrections",
    totalPoints: questions.reduce((sum, question) => sum + question.points, 0),
    sections: sections.map(({ title, start, end }, index) => ({
      id: `part${index + 1}`,
      label: ["Part I", "Part II", "Part III", "Part IV"][index],
      title,
      questions: questions.slice(start, end),
    })),
  };
}
