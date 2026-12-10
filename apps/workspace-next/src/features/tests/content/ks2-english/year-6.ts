import { defineUpperKs2, field, selectWord } from "@/features/tests/content/ks2-english/upper-ks2";

const prefixes = ["re", "dis", "inter", "in", "im"];
const register = ["formal", "informal"];
const poemTypes = ["acrostic", "limerick", "haiku", "nonsense"];
const textTypes = ["persuasive", "descriptive", "recounting", "reporting"];
const adverbTypes = ["when", "where", "why", "how"];
const pronouns = ["whose", "where", "who", "whom"];

export const ks2Year6EnglishPreTest = defineUpperKs2(6, "pre", ({ text, single, multi, selectAll }) => [
  single(1, "Choose the prefix that completes ___audible, meaning not loud enough to be heard.", prefixes, "in"),
  text(2, "Add a suffix to comfort to complete the sentence. The dog was sitting ___ under the table.", "comfortably"),
  single(3, "Which word means to walk in a relaxed, unhurried way?", ["talk", "pause", "stroll", "run"], "stroll"),
  single(4, "Choose an antonym for accept.", ["exit", "worse", "decline", "expensive"], "decline"),
  single(5, "Is this sentence formal or informal? I am pleased to inform you that you have been selected for the football team.", register, "formal"),
  single(6, "Which type of poem originated in Japan and has three lines with a set number of syllables?", poemTypes, "haiku"),
  text(7, "What do we call a comparison of two things using like or as?", "simile"),
  single(8, "Identify the type of text. I remember when I was a young child, I had to eat my greens.", textTypes, "recounting"),
  multi(9, "Use aloud and allowed to complete the sentence. The children were never ___ to talk ___ in the school library.", [
    field("First blank", "allowed"), field("Second blank", "aloud"),
  ]),
  text(10, "Correct the misspellings and rewrite the full sentence. Eye red the hole storey.", "I read the whole story.", true),
  text(11, "Add an apostrophe to the word that needs one. Type only the corrected word. All of the ten kittens paws were dirty.", "kittens’"),
  single(12, "Select the word with a silent letter. The ballet teacher was upset.", ["The", "ballet", "teacher", "was", "upset"], "ballet"),
  text(13, "What is a book that gives you words with the same or similar meanings called?", "thesaurus"),
  multi(14, "Select the incorrect verb form and type the correction. I done my homework last night.", [
    selectWord("Incorrect verb form", "I done my homework last night.", "done"), field("Correct form", "did"),
  ]),
  multi(15, "Select the adverb and say what it tells us. The farmer carefully walked through the muddy field.", [
    selectWord("Adverb", "The farmer carefully walked through the muddy field.", "carefully"),
    field("What does it tell us?", "how", adverbTypes),
  ]),
  single(16, "Choose the modal verb that expresses inability in the present. We ___ go fishing today because it is too cold.", ["can", "can’t", "could", "needn’t"], "can’t"),
  selectAll(17, "Select the three noun phrases. The big boy was wearing his new trainers on the running track.",
    ["The big boy", "was wearing", "his new trainers", "on the running track", "the running track"],
    ["The big boy", "his new trainers", "the running track"]),
  single(18, "Choose the relative pronoun. What is the address of the boy ___ racket you borrowed?", pronouns, "whose"),
  text(19, "Rewrite the sentence with commas around the extra information. The thief who was sneaking around outside decided not to break in.",
    "The thief, who was sneaking around outside, decided not to break in.", true),
  text(20, "Rewrite the sentence with a semicolon in the correct place. We are selling our house we want someone to buy it soon.",
    "We are selling our house; we want someone to buy it soon.", true),
]);

export const ks2Year6EnglishPostTest = defineUpperKs2(6, "post", ({ text, single, multi, selectAll }) => [
  single(1, "Choose the prefix that completes ___appear, meaning to cease to be visible.", prefixes, "dis"),
  text(2, "Add a suffix to refer to complete the sentence. The teacher ___ the pupil to the headmaster.", "referred"),
  single(3, "Choose a synonym for leave.", ["lead", "gather", "depart", "forget"], "depart"),
  single(4, "Choose an antonym for cheap.", ["moot", "expensive", "decline", "worse"], "expensive"),
  single(5, "Is this sentence formal or informal? Hi! I’m writing to let you know you’re on the football team.", register, "informal"),
  single(6, "Which type of poem makes little sense but can sound interesting or funny?", poemTypes, "nonsense"),
  text(7, "What is the repetition of the same sound at the beginning of nearby words called?", "alliteration"),
  single(8, "Identify the type of text. There were green peas and yellow peppers set out around the chicken and rice.", textTypes, "descriptive"),
  multi(9, "Use site and sight to complete the sentence. I enjoyed the ___ of watching the workers on the construction ___.", [
    field("First blank", "sight"), field("Second blank", "site"),
  ]),
  text(10, "Correct the misspellings and rewrite the full sentence. Eye threw the bawl over their.", "I threw the ball over there.", true),
  text(11, "Add an apostrophe to the word that needs one. Type only the corrected word. The two teams match was on Friday.", "teams’"),
  single(12, "Select the word with a silent letter. The gnome crept into the clearing.", ["The", "gnome", "crept", "into", "clearing"], "gnome"),
  text(13, "What is a book that tells you what a word means called?", "dictionary"),
  multi(14, "Select the incorrect verb form and type the correction. The doors is open today.", [
    selectWord("Incorrect verb form", "The doors is open today.", "is"), field("Correct form", "are"),
  ]),
  multi(15, "Select the adverbial phrase and say what it tells us. The teacher calls the roll at the beginning of the class.", [
    field("Adverbial phrase", "at the beginning of the class", ["The teacher", "calls the roll", "at the beginning of the class"]),
    field("What does it tell us?", "when", adverbTypes),
  ]),
  single(16, "Choose the modal verb that expresses inability in the past. Yesterday they ___ find the car keys in the usual places.", ["can’t", "mustn’t", "couldn’t", "needn’t"], "couldn’t"),
  selectAll(17, "Select the subject noun phrase and the noun phrase after is. The best defence against sunburn is a strong lotion.",
    ["The best defence against sunburn", "against sunburn", "is a strong lotion", "a strong lotion"],
    ["The best defence against sunburn", "a strong lotion"]),
  single(18, "Choose the word that introduces the relative clause. A cinema is a building ___ people go to see films.", pronouns, "where"),
  text(19, "Rewrite the sentence with commas around the extra information. Mr. Smith the butcher packaged up the meat we had ordered.",
    ["Mr. Smith, the butcher, packaged up the meat we had ordered.", "Mr Smith, the butcher, packaged up the meat we had ordered."], true),
  text(20, "Rewrite the sentence with a semicolon in the correct place. Andy owned a cat, a dog and a pony he kept them in a wooden house.",
    ["Andy owned a cat, a dog and a pony; he kept them in a wooden house.", "Andy owned a cat, a dog, and a pony; he kept them in a wooden house."], true),
]);
