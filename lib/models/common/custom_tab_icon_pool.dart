/// 自定义标签页「更多图标」选择器数据池（docs/ui/CUSTOM-NAV-TAB-DESIGN.md
/// §六扩展）：Material 图标精选分组 + Unicode emoji 常用分类集。
/// 纯静态数据，勿写逻辑；emoji 串以空格分隔（emoji 是代理对，禁 split('')）。
library;

import 'package:material_ui/material_ui.dart';

/// Material 图标分组（key 用图标名，选中即记 iconKey）
final Map<String, IconData> customTabIconPool = {
  for (final group in customTabIconPoolGroups)
    for (final (name, icon) in group.$3) name: icon ?? Icons.play_circle_outline,
};

/// 分组定义：(组名, emoji, [(图标名, IconData)])——IconData 直接引用 Icons
/// 常量，图标名供搜索
typedef CustomTabIconGroup = (String, String, List<(String, IconData?)>);

(String, String, List<(String, IconData?)>) _g(
        String name, String emoji, List<(String, IconData?)> items) =>
    (name, emoji, items);

final List<CustomTabIconGroup> customTabIconPoolGroups = [
  _g('影视', '🎬', [
    ('movie', Icons.movie), ('movie_creation', Icons.movie_creation),
    ('theaters', Icons.theaters), ('live_tv', Icons.live_tv),
    ('play_circle', Icons.play_circle), ('play_arrow', Icons.play_arrow),
    ('pause_circle', Icons.pause_circle), ('stop_circle', Icons.stop_circle),
    ('skip_next', Icons.skip_next), ('skip_previous', Icons.skip_previous),
    ('replay', Icons.replay), ('shuffle', Icons.shuffle),
    ('queue_music', Icons.queue_music), ('library_music', Icons.library_music),
    ('library_books', Icons.library_books), ('video_library', Icons.video_library),
    ('subscriptions', Icons.subscriptions), ('ondemand_video', Icons.ondemand_video),
    ('smart_display', Icons.smart_display), ('slideshow', Icons.slideshow),
    ('text_fields', Icons.text_fields), ('closed_caption', Icons.closed_caption),
    ('volume_up', Icons.volume_up), ('graphic_eq', Icons.graphic_eq),
    ('speaker', Icons.speaker), ('headphones', Icons.headphones),
    ('mic', Icons.mic), ('radio', Icons.radio),
    ('podcasts', Icons.podcasts), ('equalizer', Icons.equalizer),
  ]),
  _g('内容', '📚', [
    ('menu_book', Icons.menu_book), ('book', Icons.book),
    ('auto_stories', Icons.auto_stories), ('import_contacts', Icons.import_contacts),
    ('article', Icons.article), ('description', Icons.description),
    ('note', Icons.note), ('edit_note', Icons.edit_note),
    ('newspaper', Icons.newspaper), ('feed', Icons.feed),
    ('photo', Icons.photo), ('image', Icons.image),
    ('photo_library', Icons.photo_library), ('collections', Icons.collections),
    ('landscape', Icons.landscape), ('camera_alt', Icons.camera_alt),
    ('animation', Icons.animation), ('palette', Icons.palette),
    ('brush', Icons.brush), ('draw', Icons.draw),
    ('emoji_emotions', Icons.emoji_emotions), ('emoji_events', Icons.emoji_events),
    ('sticky_note_2', Icons.sticky_note_2), ('folder', Icons.folder),
    ('folder_open', Icons.folder_open), ('topic', Icons.topic),
    ('category', Icons.category), ('widgets', Icons.widgets),
    ('extension', Icons.extension), ('apps', Icons.apps),
  ]),
  _g('生活', '🏠', [
    ('home', Icons.home), ('cottage', Icons.cottage), ('apartment', Icons.apartment),
    ('storefront', Icons.storefront), ('store', Icons.store),
    ('shopping_cart', Icons.shopping_cart), ('shopping_bag', Icons.shopping_bag),
    ('local_mall', Icons.local_mall), ('card_giftcard', Icons.card_giftcard),
    ('restaurant', Icons.restaurant), ('restaurant_menu', Icons.restaurant_menu),
    ('local_cafe', Icons.local_cafe), ('local_bar', Icons.local_bar),
    ('fastfood', Icons.fastfood), ('cake', Icons.cake),
    ('coffee', Icons.coffee), ('sports_bar', Icons.sports_bar),
    ('fitness_center', Icons.fitness_center), ('sports_esports', Icons.sports_esports),
    ('sports_basketball', Icons.sports_basketball), ('sports_soccer', Icons.sports_soccer),
    ('pool', Icons.pool), ('park', Icons.park),
    ('pets', Icons.pets), ('eco', Icons.eco),
    ('local_florist', Icons.local_florist), ('chair', Icons.chair),
    ('bed', Icons.bed), ('kitchen', Icons.kitchen),
    ('light_mode', Icons.light_mode), ('dark_mode', Icons.dark_mode),
  ]),
  _g('出行', '🚗', [
    ('directions_car', Icons.directions_car), ('directions_bus', Icons.directions_bus),
    ('directions_railway', Icons.directions_railway), ('flight', Icons.flight),
    ('directions_boat', Icons.directions_boat), ('two_wheeler', Icons.two_wheeler),
    ('local_taxi', Icons.local_taxi), ('map', Icons.map),
    ('map_outlined', Icons.map_outlined), ('navigation', Icons.navigation),
    ('explore', Icons.explore), ('location_on', Icons.location_on),
    ('near_me', Icons.near_me), ('tour', Icons.tour),
    ('travel_explore', Icons.travel_explore), ('luggage', Icons.luggage),
    ('beach_access', Icons.beach_access), ('terrain', Icons.terrain),
    ('public', Icons.public), ('language', Icons.language),
    ('rocket_launch', Icons.rocket_launch), ('satellite_alt', Icons.satellite_alt),
    ('traffic', Icons.traffic), ('route', Icons.route),
  ]),
  _g('工具', '🔧', [
    ('settings', Icons.settings), ('build', Icons.build),
    ('handyman', Icons.handyman), ('construction', Icons.construction),
    ('plumbing', Icons.plumbing), ('electrical_services', Icons.electrical_services),
    ('science', Icons.science), ('biotech', Icons.biotech),
    ('calculate', Icons.calculate), ('functions', Icons.functions),
    ('code', Icons.code), ('terminal', Icons.terminal),
    ('bug_report', Icons.bug_report), ('search', Icons.search),
    ('manage_search', Icons.manage_search), ('filter_alt', Icons.filter_alt),
    ('tune', Icons.tune), ('toggle_on', Icons.toggle_on),
    ('power', Icons.power), ('battery_full', Icons.battery_full),
    ('usb', Icons.usb), ('bluetooth', Icons.bluetooth),
    ('wifi', Icons.wifi), ('cloud', Icons.cloud),
    ('sync', Icons.sync), ('refresh', Icons.refresh),
    ('download', Icons.download), ('upload', Icons.upload),
    ('save', Icons.save), ('print', Icons.print),
  ]),
  _g('办公', '💼', [
    ('work', Icons.work), ('business_center', Icons.business_center),
    ('school', Icons.school), ('cast_for_education', Icons.cast_for_education),
    ('assignment', Icons.assignment), ('fact_check', Icons.fact_check),
    ('checklist', Icons.checklist), ('task_alt', Icons.task_alt),
    ('event', Icons.event), ('calendar_month', Icons.calendar_month),
    ('schedule', Icons.schedule), ('timer', Icons.timer),
    ('alarm', Icons.alarm), ('mail', Icons.mail),
    ('drafts', Icons.drafts), ('send', Icons.send),
    ('chat', Icons.chat), ('forum', Icons.forum),
    ('comment', Icons.comment), ('question_answer', Icons.question_answer),
    ('contact_page', Icons.contact_page), ('groups', Icons.groups),
    ('person', Icons.person), ('badge', Icons.badge),
    ('account_balance', Icons.account_balance), ('attach_money', Icons.attach_money),
    ('payments', Icons.payments), ('receipt_long', Icons.receipt_long),
    ('analytics', Icons.analytics), ('bar_chart', Icons.bar_chart),
    ('pie_chart', Icons.pie_chart), ('table_chart', Icons.table_chart),
  ]),
  _g('健康', '❤️', [
    ('favorite', Icons.favorite), ('favorite_border', Icons.favorite_border),
    ('health_and_safety', Icons.health_and_safety), ('medical_services', Icons.medical_services),
    ('local_hospital', Icons.local_hospital), ('medication', Icons.medication),
    ('vaccines', Icons.vaccines), ('monitor_heart', Icons.monitor_heart),
    ('healing', Icons.healing), ('sanitizer', Icons.sanitizer),
    ('masks', Icons.masks), ('clean_hands', Icons.clean_hands),
    ('self_improvement', Icons.self_improvement), ('spa', Icons.spa),
    ('psychology', Icons.psychology), ('accessibility_new', Icons.accessibility_new),
    ('elderly', Icons.elderly), ('pregnant_woman', Icons.pregnant_woman),
    ('baby_changing_station', Icons.baby_changing_station), ('child_care', Icons.child_care),
    ('shield', Icons.shield), ('security', Icons.security),
    ('verified_user', Icons.verified_user), ('gpp_good', Icons.gpp_good),
  ]),
  _g('符号', '⭐', [
    ('star', Icons.star), ('star_border', Icons.star_border),
    ('grade', Icons.grade), ('auto_awesome', Icons.auto_awesome),
    ('flare', Icons.flare), ('blur_on', Icons.blur_on),
    ('bolt', Icons.bolt), ('flash_on', Icons.flash_on),
    ('whatshot', Icons.whatshot), ('local_fire_department', Icons.local_fire_department),
    ('water_drop', Icons.water_drop), ('air', Icons.air),
    ('nights_stay', Icons.nights_stay), ('cloud_done', Icons.cloud_done),
    ('check_circle', Icons.check_circle), ('cancel', Icons.cancel),
    ('help', Icons.help), ('info', Icons.info),
    ('warning', Icons.warning), ('error', Icons.error),
    ('priority_high', Icons.priority_high), ('label', Icons.label),
    ('bookmark', Icons.bookmark), ('push_pin', Icons.push_pin),
    ('link', Icons.link), ('share', Icons.share),
    ('thumb_up', Icons.thumb_up), ('thumb_down', Icons.thumb_down),
    ('visibility', Icons.visibility), ('visibility_off', Icons.visibility_off),
    ('lock', Icons.lock), ('key', Icons.key),
  ]),
];

/// emoji 分类集（常用子集，空格分隔——代理对禁按字符切）
final List<(String, String, List<String>)> customTabEmojiGroups = [
  ('表情', '😀', _emojiList(
      '😀 😃 😄 😁 😆 😅 😂 🤣 🥲 🥹 😊 😇 🙂 🙃 😉 😌 😍 🥰 😘 😗 😙 😚 😋 😛 😝 😜 🤪 🤨 🧐 🤓 😎 🥸 🤩 🥳 😏 😒 😞 😔 😟 😕 🙁 ☹️ 😣 😖 😫 😩 🥺 😢 😭 😤 😠 😡 🤬 🤯 😳 🥵 🥶 😱 😨 😰 😥 😓 🤗 🤔 🤭 🤫 🤥 😶 😐 😑 😬 🙄 😯 😦 😧 😮 😲 🥱 😴 🤤 😪 😵 🤐 🥴 🤢 🤮 🤧 😷 🤒 🤕 🤑 🤠 😈 👿 🤡 💩 👻 💀 ☠️ 👽 🤖')),
  ('手势', '👍', _emojiList(
      '👋 🤚 🖐 ✋ 🖖 👌 🤌 🤏 ✌️ 🤞 🤟 🤘 🤙 👈 👉 👆 👇 ☝️ 👍 👎 ✊ 👊 🤛 🤜 👏 🙌 👐 🤲 🤝 🙏 ✍️ 💅 🤳 💪 🦾 🦵 🦶 👂 👃 🧠 🫀 🫁 🦷 🦴 👀 👁 👅 👄 💋 🩸')),
  ('动物', '🐱', _emojiList(
      '🐶 🐱 🐭 🐹 🐰 🦊 🐻 🐼 🐨 🐯 🦁 🐮 🐷 🐸 🐵 🙈 🙉 🙊 🐒 🐔 🐧 🐦 🐤 🦆 🦅 🦉 🦇 🐺 🐗 🐴 🦄 🐝 🐛 🦋 🐌 🐞 🐜 🪰 🦂 🐢 🐍 🦎 🐙 🦑 🦐 🦞 🦀 🐡 🐠 🐟 🐬 🐳 🐋 🦈 🐊 🐅 🐆 🦓 🦍 🐘 🦛 🐪 🦒 🦘 🐃 🐂 🐄 🐎 🐖 🐏 🐑 🦙 🐐 🦌 🐕 🐩 🐈 🐓 🦃 🦚 🦜 🦢 🕊 🐇 🦝 🦨 🦡 🦦 🦥 🐁 🐀 🐿 🦔')),
  ('植物食物', '🍎', _emojiList(
      '🌱 🌿 ☘️ 🍀 🎍 🍃 🍂 🍁 🌷 🌹 🥀 🌺 🌸 🌼 🌻 💐 🍄 🌴 🌵 🌲 🌳 🌍 🌎 🌏 🌑 🌙 ☀️ ⭐ 🌈 ☁️ ⚡ ❄️ 🔥 💧 🌊 '
      '🍏 🍎 🍐 🍊 🍋 🍌 🍉 🍇 🍓 🫐 🍈 🍒 🍑 🥭 🍍 🥥 🥝 🍅 🍆 🥑 🥦 🥬 🥒 🌽 🥕 🧄 🧅 🥔 🍠 🥜 🌰 🍞 🥐 🥖 🧀 🥚 🍳 🥞 🧇 🥓 🍗 🍖 🌭 🍔 🍟 🍕 🥪 🌮 🌯 🥗 🍜 🍝 🍲 🍛 🍣 🍱 🥟 🍤 🍙 🍚 🍥 🍧 🍨 🍦 🥧 🧁 🍰 🎂 🍮 🍭 🍬 🍫 🍿 🍩 🍪 ☕ 🍵 🧃 🥤 🧋 🍺 🍻 🥂 🍷 🥃')),
  ('活动', '⚽', _emojiList(
      '⚽ 🏀 🏈 ⚾ 🥎 🎾 🏐 🏉 🥏 🎱 🏓 🏸 🏒 🥍 🏑 🥅 ⛳ 🏹 🎣 🥊 🥋 🎽 🛹 🛼 ⛸ 🥌 🎿 ⛷ 🏂 🏋️ 🤼 🤸 ⛹️ 🤺 🤾 🏌️ 🏇 🧘 🏄 🏊 🤽 🚣 🧗 🚴 🚵 🎪 🧵 🎗 🎖 🏅 🏆 🥇 🥈 🥉 🎯 🎳 🎮 🎰 🧩 '
      '🎭 🎨 🎬 🎤 🎧 🎼 🎹 🥁 🎷 🎺 🎸 🎻 🪕 🎲 ♟ 🧸 🪄 🎈 🎉 🎊 🎁 🎀')),
  ('旅行', '🚗', _emojiList(
      '🚗 🚕 🚙 🚌 🚎 🏎 🚓 🚑 🚒 🚐 🛻 🚚 🚛 🚜 🛴 🚲 🛵 🏍 🚨 🚔 🚍 🚘 🚖 🚡 🚠 🚟 🚃 🚋 🚞 🚝 🚄 🚅 🚈 🚂 🚆 🚇 🚊 🚉 ✈️ 🛫 🛬 🛩 💺 🛰 🚀 🛸 🚁 🛶 ⛵ 🚤 🛥 🛳 ⛴ 🚢 ⚓ 🪝 ⛽ 🚧 🚦 🚥 🗺 🗿 🗽 🗼 🏰 🏯 🏟 🎡 🎢 🎠 ⛲ ⛱ 🏖 🏝 🏜 🌋 ⛰ 🏔 🗻 🏕 ⛺ 🏠 🏡 🏘 🏚 🏗 🏭 🏢 🏬 🏣 🏤 🏥 🏦 🏨 🏪 🏫 🏩 💒 ⛪ 🕌 🕍 🛕 🕋')),
  ('物品', '💡', _emojiList(
      '⌚ 📱 💻 ⌨️ 🖥 🖨 🖱 🕹 💽 💾 💿 📀 📷 📹 🎥 📞 ☎️ 📺 📻 🎙 ⏰ ⏱ ⌛ ⏳ 📡 🔋 🔌 💡 🔦 🕯 🧯 🛢 💸 💵 💴 💶 💷 💰 💳 💎 ⚖️ 🪜 🧰 🔧 🔨 ⚒ 🛠 ⛏ 🔩 ⚙️ 🧲 🧨 🔫 💣 🧨 🔪 🗡 ⚔️ 🛡 🚬 ⚰️ 🏺 🔮 📿 🧿 💈 ⚛️ 📵 🔕 🔔 ♻️ 🔱 📛 🔰 ⭕ ❌ ❎ ‼️ ⁉️ ❓ ❔ ‽ 💢 🉐 🈶 🈚 ✅ 🉑 ☑️ ✔️ ❇️ ✳️ ❇️ 〽️ ⚠️ 🚸 🔱 ⚜️ 🔰 ♻️ ✳️ ❎ 🌐 💠 Ⓜ️ 🌀 💤 🏧 🚾 ♿ 🅿️ 🈳 🈂️ 🛂 🛃 🛄 🛅')),
  ('符号', '❤️', _emojiList(
      '❤️ 🧡 💛 💚 💙 💜 🖤 🤍 🤎 💔 ❣️ 💕 💞 💓 💗 💖 💘 💝 💟 ☮️ ✝️ ☪️ 🕉 ☸️ ✡️ 🔯 🕎 ☯️ ☦️ 🛐 ⛎ ♈ ♉ ♊ ♋ ♌ ♍ ♎ ♏ ♐ ♑ ♒ ♓ 🆔 ⚛️ 🉑 ☢️ ☣️ 📴 📳 🈶 🈚 🈸 🈺 🈷️ ✴️ 🆚 💯 🔞 📶 🈹 🈳 🈂️ 🛂 🛃 🛄 🅰️ 🅱️ 🆎 🆑 🅾️ 🆘 ❗ ❕ ❓ ❔ ‼️ ⁉️ 💤 🔅 🔆 🃏 🀄 🎴')),
];

List<String> _emojiList(String s) =>
    s.split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
