/// 播放场景（docs/player/CONTROL-BAR-UNIFY-DESIGN.md D10）：共享控制层的渲染裁剪
/// 参数，宿主显式传入（detail=vod、live=live），缺省 vod。
///
/// scene 只裁剪场景专属钮（选集/画质/循环/解析/弹幕组/三点）；
/// seek 类控件（进度条/时间/倍速）不按 scene 裁剪，按 `duration > 0`
/// 运行时判定——假电视（m3u8/mp4 点播内容扔进电视列表）照常出 seek 控件，
/// 真电视（duration==0）回落 ● LIVE 徽标占位。
enum PlayerScene { vod, live }
