import { defineUpperKs2, field, selectWord } from "@/features/tests/content/ks2-english/upper-ks2";

const prefixes = ["un", "dis", "mis", "pre", "sub"];
const genres = ["fantasy", "science fiction", "adventure", "mystery"];
const breakMeanings = ["pause during an activity", "separate into pieces", "interruption"];
const negativePrefixes = ["in", "il", "ir"];
const wordPrefixes = ["super", "inter", "anti", "sub", "micro", "uni"];
const pronouns = ["whose", "who", "whom"];
const adverbTypes = ["how", "where", "when"];
const factOrOpinion = ["opinion", "fact"];

export const ks2Year5EnglishPreTest = defineUpperKs2(5, "pre", ({ text, single, multi }) => [
  text(1, "Write the root word for unlikely, dislike and likely.", "like"),
  single(2, "Choose the prefix that makes a word meaning lack of respect: ___respect.", prefixes, "dis"),
  text(3, "Write the missing prefix in ___scope. The completed word means something used to view very small objects.", "micro"),
  text(4, "Add a suffix to sad to complete the sentence. It was the ___ I had ever felt.", "saddest"),
  multi(5, "Use night and knight to complete the sentence. The brave ___ galloped on his horse through the ___.", [
    field("First blank", "knight"), field("Second blank", "night"),
  ]),
  single(6, "Identify the type of text. Jessica Hill was born 24 October 1865 in Sheffield.", ["diary", "instructions", "biography", "newspaper"], "biography"),
  single(7, "Identify the genre. A story including outer space, time travel and the future.", genres, "science fiction"),
  single(8, "What does break mean in this sentence? The children had managed to break the swing.", breakMeanings, "separate into pieces"),
  multi(9, "Complete the definitions. Facts are ___ pieces of information and opinions are based on ___ thoughts and feelings.", [
    field("Facts are…", "true", ["false", "true"]), field("Opinions are based on…", "personal", ["true", "personal"]),
  ]),
  multi(10, "Label each clause as fact or opinion. Most dogs have four legs, and they are wonderful pets.", [
    field("Most dogs have four legs", "fact", factOrOpinion), field("They are wonderful pets", "opinion", factOrOpinion),
  ]),
  multi(11, "Choose the correct prefix for each word.", [
    field("___logical", "il", negativePrefixes), field("___regular", "ir", negativePrefixes), field("___visible", "in", negativePrefixes),
  ]),
  single(12, "Choose the missing prefix. Sophie was given ___biotics when she was in the hospital.", wordPrefixes, "anti"),
  text(13, "Add the suffix -ing to transfer. Write the whole word.", "transferring"),
  multi(14, "Use weary and wary to complete the sentence. You should be ___ of lions when they are ___ and want to sleep.", [
    field("First blank", "wary"), field("Second blank", "weary"),
  ]),
  text(15, "Rewrite the dialogue with speech marks. Stop, the teacher shouted. You need to listen to me!", [
    "“Stop,” the teacher shouted. “You need to listen to me!”",
    "‘Stop,’ the teacher shouted. ‘You need to listen to me!’",
  ], true),
  multi(16, "Select the incorrect word and rewrite the sentence correctly. He were going to the park.", [
    selectWord("Incorrect word", "He were going to the park.", "were"),
    field("Corrected sentence", "He was going to the park.", undefined, true),
  ]),
  single(17, "Select the modal verb. The teacher agreed they could go on the field trip.", ["agreed", "could", "go", "trip"], "could"),
  single(18, "Choose the relative pronoun. I need someone ___ can look after my cat and dog.", pronouns, "who"),
  multi(19, "Select the adverb and say what it tells us about the verb. The children played happily in the park.", [
    selectWord("Adverb", "The children played happily in the park.", "happily"), field("What does it tell us?", "how", adverbTypes),
  ]),
  text(20, "Rewrite the sentence with commas to show parenthesis. The girls who were called Freya and Ella played in the tree house.",
    "The girls, who were called Freya and Ella, played in the tree house.", true),
]);

export const ks2Year5EnglishPostTest = defineUpperKs2(5, "post", ({ text, single, multi }) => [
  text(1, "Write the root word for unreliable, reliable and relying.", "rely"),
  single(2, "Choose the prefix that completes ___marine.", prefixes, "sub"),
  text(3, "Write the missing prefix in ___active. The completed word means not involving physical activity.", "in"),
  text(4, "Add a suffix to merry to complete the sentence. The band ___ played their tunes.", "merrily"),
  multi(5, "Use lead and led to complete the sentence. The man ___ his horse up the hill to the ___ mine.", [
    field("First blank", "led"), field("Second blank", "lead"),
  ]),
  single(6, "Identify the type of text. If I had a paintbrush I would paint, / A nice picture of a lovely saint.", ["diary", "instructions", "biography", "poetry"], "poetry"),
  single(7, "Identify the genre. The characters do something exciting, dangerous or fun.", genres, "adventure"),
  single(8, "What does break mean in this sentence? It was break time at school.", breakMeanings, "pause during an activity"),
  multi(9, "Complete the definitions. Facts are ___ pieces of information and opinions are based on ___ thoughts and feelings.", [
    field("Facts are…", "true", ["false", "true"]), field("Opinions are based on…", "personal", ["true", "personal"]),
  ]),
  multi(10, "Label each clause as fact or opinion. Some monkeys live in trees, and they are cute.", [
    field("Some monkeys live in trees", "fact", factOrOpinion), field("They are cute", "opinion", factOrOpinion),
  ]),
  multi(11, "Choose the correct prefix for each word.", [
    field("___literate", "il", negativePrefixes), field("___replaceable", "ir", negativePrefixes), field("___active", "in", negativePrefixes),
  ]),
  single(12, "Choose the missing prefix. We had to ___merge the sponge into the water.", wordPrefixes, "sub"),
  text(13, "Add the suffix -ing to travel. Write the whole word.", ["travelling", "traveling"]),
  multi(14, "Use passed and past to complete the sentence. In the ___ year my brother ___ his driving test.", [
    field("First blank", "past"), field("Second blank", "passed"),
  ]),
  text(15, "Rewrite the dialogue with speech marks. Hazel said, please can I come too?", [
    "Hazel said, “Please can I come too?”", "Hazel said, ‘Please can I come too?’",
  ], true),
  multi(16, "Select the incorrect word and rewrite the sentence correctly. I are going home now.", [
    selectWord("Incorrect word", "I are going home now.", "are"),
    field("Corrected sentence", "I am going home now.", undefined, true),
  ]),
  single(17, "Select the modal verb. We must eat healthy food.", ["We", "must", "eat", "healthy", "food"], "must"),
  single(18, "Choose the relative pronoun. I have a friend ___ car is very beautiful.", pronouns, "whose"),
  multi(19, "Select the adverb and say what it tells us about the verb. Our parents were waiting nearby to meet us.", [
    selectWord("Adverb", "Our parents were waiting nearby to meet us.", "nearby"), field("What does it tell us?", "where", adverbTypes),
  ]),
  text(20, "Rewrite the sentence with commas to show parenthesis. The chicken coop which Harry’s dad had built had been at the school for years.",
    "The chicken coop, which Harry’s dad had built, had been at the school for years.", true),
]);
