// Emojis offered for a space's icon, with English words to search them by.
// Any other emoji still works: type it in the search field (Win + . opens the Windows picker).
const EMOJIS = [
  ['🏠', 'home house'], ['💼', 'work job briefcase'], ['🎓', 'school study graduation'], ['📚', 'books read study library'],
  ['💻', 'computer laptop code dev'], ['🧑‍💻', 'developer coder dev'], ['🛠️', 'tools build fix'], ['⚙️', 'settings gear'],
  ['🚀', 'rocket launch startup ship'], ['💡', 'idea light bulb'], ['🧪', 'lab test experiment'], ['🤖', 'robot ai bot'],
  ['🎨', 'art design paint'], ['✏️', 'pencil write edit'], ['📝', 'note memo write'], ['📌', 'pin'],
  ['📅', 'calendar date plan'], ['🗂️', 'folders files'], ['📁', 'folder'], ['📊', 'chart stats data'],
  ['📈', 'growth chart up'], ['💰', 'money finance'], ['💳', 'card payment'], ['🛒', 'shopping cart buy'],
  ['🛍️', 'shopping bags'], ['🎁', 'gift present'], ['✈️', 'travel plane trip'], ['🌍', 'world earth globe'],
  ['🗺️', 'map'], ['🏖️', 'beach holiday vacation'], ['🏔️', 'mountain'], ['🌲', 'tree forest nature'],
  ['🌸', 'flower blossom'], ['🌙', 'moon night'], ['☀️', 'sun day'], ['⭐', 'star favorite'],
  ['✨', 'sparkles magic'], ['🔥', 'fire hot'], ['⚡', 'lightning fast energy'], ['❄️', 'snow winter cold'],
  ['🌈', 'rainbow'], ['💧', 'water drop'], ['🍀', 'clover luck'], ['🍎', 'apple fruit'],
  ['🍕', 'pizza food'], ['🍔', 'burger food'], ['🍣', 'sushi food'], ['🍳', 'cooking cook recipe'],
  ['☕', 'coffee cafe'], ['🍷', 'wine drink'], ['🍺', 'beer drink'], ['🧋', 'bubble tea drink'],
  ['🎮', 'game gaming play'], ['🕹️', 'joystick arcade game'], ['🎵', 'music note song'], ['🎧', 'headphones music podcast'],
  ['🎬', 'movie film video'], ['📺', 'tv television watch'], ['📷', 'camera photo'], ['🎤', 'mic microphone sing'],
  ['📰', 'news newspaper'], ['📣', 'marketing announce'], ['💬', 'chat message talk'], ['📧', 'email mail'],
  ['📱', 'phone mobile'], ['🔒', 'lock private secure'], ['🔑', 'key password'], ['🧠', 'brain mind think'],
  ['❤️', 'heart love red'], ['🧡', 'heart orange'], ['💛', 'heart yellow'], ['💚', 'heart green'],
  ['💙', 'heart blue'], ['💜', 'heart purple'], ['🖤', 'heart black'], ['🤍', 'heart white'],
  ['😀', 'smile happy grin'], ['😊', 'smile blush happy'], ['😎', 'cool sunglasses'], ['🤓', 'nerd geek'],
  ['🥳', 'party celebrate'], ['😴', 'sleep tired'], ['🤔', 'think hmm'], ['😇', 'angel halo'],
  ['👻', 'ghost'], ['👽', 'alien'], ['💀', 'skull'], ['🙏', 'pray thanks please'],
  ['👍', 'thumbs up ok'], ['💪', 'strong muscle gym'], ['🏃', 'run running sport'], ['🧘', 'yoga meditate calm'],
  ['⚽', 'football soccer sport'], ['🏀', 'basketball sport'], ['🎾', 'tennis sport'], ['🚴', 'bike cycling'],
  ['🏋️', 'gym weights fitness'], ['🏆', 'trophy win'], ['🎯', 'target goal focus'], ['♟️', 'chess strategy'],
  ['🐶', 'dog pet'], ['🐱', 'cat pet'], ['🦊', 'fox'], ['🐼', 'panda'],
  ['🐸', 'frog'], ['🦄', 'unicorn'], ['🐝', 'bee'], ['🦋', 'butterfly'],
  ['🐙', 'octopus'], ['🐳', 'whale'], ['🦖', 'dinosaur'], ['🐧', 'penguin'],
  ['🏥', 'hospital health'], ['💊', 'pill health medicine'], ['👶', 'baby kid'], ['👨‍👩‍👧', 'family'],
  ['🏡', 'house garden home'], ['🏢', 'office building company'], ['🏫', 'school building'], ['⛪', 'church'],
  ['🚗', 'car drive'], ['🚆', 'train'], ['⚓', 'anchor'], ['🧭', 'compass explore'],
  ['🔍', 'search find'], ['🧩', 'puzzle extension'], ['🎲', 'dice random'], ['📦', 'box package'],
  ['🗓️', 'schedule planner'], ['⏰', 'alarm clock time'], ['✅', 'check done todo'], ['❗', 'important alert'],
  ['🟥', 'red square'], ['🟧', 'orange square'], ['🟨', 'yellow square'], ['🟩', 'green square'],
  ['🟦', 'blue square'], ['🟪', 'purple square'], ['⬛', 'black square'], ['⬜', 'white square'],
];

// Emojis whose words contain every word of the query. Anything that isn't plain letters
// (an emoji pasted or typed with Win + .) is offered as it is.
function findEmojis(query) {
  const q = String(query || '').trim().toLowerCase();
  if (!q) return EMOJIS.map((e) => e[0]);
  if (/[^\x00-\x7F]/.test(q)) return [q];
  const words = q.split(/\s+/);
  return EMOJIS.filter(([, k]) => words.every((w) => k.split(' ').some((x) => x.startsWith(w)))).map((e) => e[0]);
}

if (typeof module !== 'undefined') module.exports = { EMOJIS, findEmojis };
