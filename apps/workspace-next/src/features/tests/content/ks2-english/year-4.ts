import type { AnswerPart, MultiTextQuestion, QuestionBase, SingleChoiceQuestion, TestDefinition, TestQuestion, TextQuestion } from "@/features/tests/lib/types";

type Paper = "pre" | "post";

const choice = (word: string) => ({ value: word, label: word });

function answerPart(id: string, accepted: string[], normalizer: AnswerPart["normalizer"] = "englishText"): AnswerPart {
  return { id, accepted, points: 1, normalizer };
}

function definePaper(paper: Paper, buildQuestions: (question: ReturnType<typeof questionBuilders>) => TestQuestion[]): TestDefinition {
  const questions = buildQuestions(questionBuilders(paper));
  return {
    id: `ks2-year-4-english-${paper}-test`,
    title: `KS2 Year 4 English ${paper === "pre" ? "Pre" : "Post"}-Test`,
    subject: "English",
    level: "Key Stage 2 · Year 4",
    status: "draft",
    durationMinutes: 30,
    suggestedTimer: true,
    resultMode: "scoreWithCorrections",
    totalPoints: questions.reduce((total, question) => total + question.points, 0),
    sections: [
      { id: "part1", label: "Part I", title: "Vocabulary and word building", questions: questions.slice(0, 7) },
      { id: "part2", label: "Part II", title: "Homophones and spelling patterns", questions: questions.slice(7, 11) },
      { id: "part3", label: "Part III", title: "Paragraphs and spelling corrections", questions: questions.slice(11, 14) },
      { id: "part4", label: "Part IV", title: "Grammar and punctuation", questions: questions.slice(14) },
    ],
  };
}

function questionBuilders(paper: Paper) {
  function base(number: number, prompt: string, points = 1): QuestionBase {
    return { id: `ks2-y4-eng-${paper}-q${number}`, number, prompt, points };
  }

  function text(number: number, prompt: string, accepted: string[], options: {
    display?: string;
    normalizer?: AnswerPart["normalizer"];
    promptParts?: QuestionBase["promptParts"];
  } = {}): TextQuestion {
    return {
      ...base(number, prompt),
      type: "text",
      placeholder: "Type your answer",
      promptParts: options.promptParts,
      grading: { mode: "auto", display: options.display ?? accepted[0], parts: [answerPart("answer", accepted, options.normalizer)] },
    };
  }

  function single(number: number, prompt: string, words: string[], correct: string): SingleChoiceQuestion {
    return {
      ...base(number, prompt),
      type: "singleChoice",
      choices: words.map(choice),
      grading: { mode: "auto", display: correct, parts: [answerPart("answer", [correct])] },
    };
  }

  function gaps(number: number, prompt: string, blanks: Array<{ label: string; correct: string; options?: string[] }>): MultiTextQuestion {
    return {
      ...base(number, prompt, blanks.length),
      type: "multiText",
      compact: true,
      fields: blanks.map((blank, index) => ({
        id: `blank${index + 1}`,
        label: blank.label,
        ...(blank.options ? { options: blank.options.map(choice), control: "select" as const } : {}),
      })),
      grading: {
        mode: "auto",
        display: blanks.map(({ correct }) => correct).join(" / "),
        parts: blanks.map(({ correct }, index) => answerPart(`blank${index + 1}`, [correct])),
      },
    };
  }

  function spelling(sentence: string, corrections: Array<[string, string]>): MultiTextQuestion {
    const words = [...new Set(sentence.match(/[A-Za-z]+/g) ?? [])].map(choice);
    return {
      ...base(14, `Select the three misspelled or misused words in sentence order. Type the correction for each one. ${sentence}`, corrections.length),
      type: "multiText",
      compact: true,
      fields: corrections.flatMap((_, index) => [
        { id: `word${index + 1}`, label: `Word ${index + 1} to correct`, options: words, control: "select" as const },
        { id: `correction${index + 1}`, label: `Correction ${index + 1}` },
      ]),
      grading: {
        mode: "auto",
        display: corrections.map(([word, correct]) => `${word} → ${correct}`).join(" / "),
        parts: corrections.flatMap(([word, correct], index) => [
          answerPart(`word${index + 1}`, [word]),
          answerPart(`correction${index + 1}`, [correct]),
        ]),
        markGroups: corrections.map((_, index) => ({
          id: `pair${index + 1}`,
          partIds: [`word${index + 1}`, `correction${index + 1}`],
          minCorrect: 2,
          points: 1,
        })),
      },
    };
  }

  function pronoun(before: string, words: string, after: string, correct: string): TextQuestion {
    const instruction = "Write the pronoun that replaces the underlined words. ";
    return text(17, instruction + before + words + after, [correct], {
      promptParts: [{ text: instruction + before }, { text: words, underline: true }, { text: after }],
    });
  }

  function speech(sentence: string, spoken: string, tag: string, alternateTag = tag): TextQuestion {
    const versions = [tag, ...(alternateTag === tag ? [] : [alternateTag])];
    return text(18, `Rewrite the full sentence with speech marks around the words that were said. ${sentence}`,
      versions.flatMap((ending) => [`“${spoken}” ${ending}`, `‘${spoken}’ ${ending}`]), { normalizer: "englishExact" });
  }

  function contraction(sentence: string): MultiTextQuestion {
    const options = ["its", "it’s"];
    return gaps(19, `Choose its or it’s for each blank. ${sentence}`, [
      { label: "First blank", correct: "its", options },
      { label: "Second blank", correct: "it’s", options },
    ]);
  }

  return { text, single, gaps, spelling, pronoun, speech, contraction };
}

export const ks2Year4EnglishPreTest = definePaper("pre", ({ text, single, gaps, spelling, pronoun, speech, contraction }) => [
  text(1, "Use the prefix inter to make a word and complete the sentence. The Olympics are an ___ competition.", ["international"]),
  text(2, "Add a suffix to turn the verb inform into a noun. Write the new word.", ["information"]),
  single(3, "Choose the correct word. Anna loves the ___ of the waves lapping at her feet.", ["information", "sensation", "preparation"], "sensation"),
  single(4, "Choose the correct spelling of the verb meaning to take air into and out of the lungs.", ["breath", "breathe", "brethe"], "breathe"),
  text(5, "Write the prefix that makes agree mean the opposite. I ___agree with the plan.", ["dis"]),
  text(6, "Unscramble pihpayl to complete the sentence with an adverb. The children played ___ in the park.", ["happily"]),
  text(7, "Add a suffix to turn the verb submit into a noun. Write the new word.", ["submission"]),
  single(8, "Choose the correct homophone. The dog likes to ___ its bones in the garden.", ["berry", "bury", "barry"], "bury"),
  gaps(9, "Use break and brake to complete the blanks. Mom uses the ___ when she is driving to make sure she does not ___ the speed limit.", [
    { label: "First blank", correct: "brake" }, { label: "Second blank", correct: "break" },
  ]),
  text(10, "Use ei, eigh, or ey to complete the word. Write the whole word. My best friend is ___t years old.", ["eight"]),
  text(11, "Write the word containing ei, eigh, or ey that starts with N and means a person who lives near your home.", ["neighbor", "neighbour"], { display: "neighbor or neighbour" }),
  text(12, "A paragraph is a group of ___ about the same main idea.", ["sentences"]),
  text(13, "A paragraph should have an introduction, sentences with supporting details and a ___.", ["conclusion"]),
  spelling("Volcanoes are gaps in the surfice of the earth and when thay erupt hot gass and lava escape.", [["surfice", "surface"], ["thay", "they"], ["gass", "gas"]]),
  text(15, "Write a conjunction that shows why Dad was angry. Dad was angry ___ our puppy had chewed his shoe.", ["because", "since", "as"], { display: "because, since or as" }),
  single(16, "Select the determiner that shows a number or amount. There were many people waiting for the bus.", ["There", "were", "many", "people", "waiting", "for", "the", "bus"], "many"),
  pronoun("Ann and I are friends and ", "Ann and I", " often go shopping together.", "we"),
  speech("Let’s go to the park and play football, suggested David.", "Let’s go to the park and play football,", "suggested David."),
  contraction("The bird sat on ___ eggs because ___ cold outside today."),
  gaps(20, "One film frightened several girls. Add the two missing apostrophes. Type the corrected forms of films and girls. The films plot was so scary that the girls screams filled the room.", [
    { label: "Correct films", correct: "film’s" }, { label: "Correct girls", correct: "girls’" },
  ]),
]);

export const ks2Year4EnglishPostTest = definePaper("post", ({ text, single, gaps, spelling, pronoun, speech, contraction }) => [
  text(1, "Use the prefix sub to make a word and complete the sentence. The boys like to ride the ___ to the ball park.", ["subway"]),
  text(2, "Add a suffix to turn the adjective possible into an adverb. Write the new word.", ["possibly"]),
  single(3, "Choose the correct word. The party needs more ___ if it is to be a success.", ["information", "sensation", "preparation"], "preparation"),
  single(4, "Choose the best exception word. Glass plates and bowls are very easy to ___ when they are dropped.", ["brake", "break", "burst"], "break"),
  text(5, "Write the prefix that completes the sentence. Daisy waited ___patiently for the bus.", ["im"]),
  text(6, "Unscramble mlpiys to complete the sentence with an adverb. This cake is ___ delicious.", ["simply"]),
  text(7, "Add a suffix to turn the verb invent into a noun. Write the new word.", ["invention"]),
  single(8, "Choose the correct homophone. The child will ___ if you take away his toys.", ["baule", "ball", "bawl"], "bawl"),
  gaps(9, "Use scene and seen to complete the blanks. After the audience had ___ the very last ___ of the play, everyone clapped loudly.", [
    { label: "First blank", correct: "seen" }, { label: "Second blank", correct: "scene" },
  ]),
  text(10, "Use ei, eigh, or ey to complete the word. Write the whole word. The spider crept toward the p___ it had trapped in its web.", ["prey"]),
  text(11, "Write the word containing ei, eigh, or ey that starts with S and names what Santa’s reindeer pull.", ["sleigh"]),
  text(12, "Paragraphs begin with a ___ sentence that tells what the paragraph is about.", ["topic"]),
  text(13, "The paragraph that introduces what the whole piece of writing is about is the ___ paragraph.", ["introductory"]),
  spelling("Most poeple know about volcanoes on this planit, but their are volcanoes in space too.", [["poeple", "people"], ["planit", "planet"], ["their", "there"]]),
  text(15, "Write a conjunction that completes the sentence. I didn’t want to get wet, ___ I took an umbrella because it was raining.", ["so"]),
  single(16, "Select the determiner that shows a number or amount. Mom packed some fruit for the picnic.", ["Mom", "packed", "some", "fruit", "for", "the", "picnic"], "some"),
  pronoun("Joe and Luke play chess because ", "Joe and Luke", " enjoy it.", "they"),
  speech("Who wants ice cream? asked Dad.", "Who wants ice cream?", "asked Dad."),
  contraction("The park has ___ fireworks show tonight because ___ New Year’s Eve."),
  gaps(20, "One TV show amused several girls. Add the two missing apostrophes. Type the corrected forms of shows and girls. The TV shows plot was so funny that the girls laughter filled the room.", [
    { label: "Correct shows", correct: "show’s" }, { label: "Correct girls", correct: "girls’" },
  ]),
]);
