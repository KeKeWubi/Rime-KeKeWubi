### About me

↓↓↓↓↓↓↓↓↓↓↓↓↓↓2026年7月20日↓↓↓↓↓↓↓↓↓↓↓↓↓↓  

可可五笔官网： https://keke.kim/  

提示：
* 使用时，只需要把本项目的全部文件拷贝到各RIME前端的“用户文件夹”（所有可用平台都叫 “Rime”），重新部署即可使用。 
* 不同平台Rime前端：（windows：小狼毫）；（MacOS：鼠须管）；（iOS：Hamster 元书/仓输入法）；（安卓：同文）；（Linux：ibus-rime）。
* 连续按 F4 (或 Ctrl+` 或 Ctrl+0 不同平台有差异）切换三种五笔方案（可可五笔 - 86版、可可五笔 - 98版、可可五笔 - 新世纪版）。
* 按 F4 (或 Ctrl+` 或 Ctrl+0 不同平台有差异）还可以切换每种方案的：中英标点、全角半角、生僻字。
* 修改方案文件 keke_wubi_XX.schema.yaml 和 全局自定义文件 default.custom.yaml 这两个文件里的配置项即可实现不同的功能，修改完要重新部署。
* 重要提醒：以上两个文件中没加备注的配置项，慎改、慎改、慎改。
* 建议使用windows版本的可可五笔生成自己的词库（支持只导入词条，能自动生成编码）导出后复制到 keke_wubi_dict/keke_wubi_XX_user.dict.yaml 重新部署即可。
* 关于在线加词，这个功能会产生大量垃圾词汇。所以：自己的词库慢慢维护，能批量导入即可。
* 关于跨平台，因为各平台功能有差异，比如在手机端或老版MacOs不支持左右shift，所以RIME移植版的可可“有限支持”英文词典。
* 关于临时拼音，可可五笔是专业的五笔软件，临时拼音（z键引导）只支持全拼，以备用户忘字时应急，RIME平台移植的可可五笔“不支持”拼音反查五笔编码。
* 关于性能：可可追求极致。以万能z模糊查询为例，发布版v1.0.0.5之后的版本兼顾了功能和性能。但发布版v1.0.0.5以前的版本，若没有这个功能，可可使用内存6M左右；增加这个功能但不使用（“禁用万能Z”状态）内存使用8M，使用这个功能但没有按z键时内存12M，唯一的情况是按z键瞬间到达36M，这足以使一个有内存洁癖的程序员心痛不已。为解决这个问题，特提供一个“无万能z键的极省内存版本”的分支供用户下载，此分支“不再”维护。main版本都包含万能z键，但默认“禁用”，按 F4 可以“临时”打开（手机端有开关），注意：打开此功能，电脑只对当前应用程序有效，苹果手机“只对本次文本编辑区域”有效。万能Z键“支持”五笔反查。
* 文件结构及主要功能解释如下：

```tree
Rime/	                              #所有可用平台都是这个配置目录
├─ default.custom.yaml              #全局补丁，修改本文件可以删除“不”用的方案（文件内有说明）
三套输入方案：
├─ keke_wubi_86.schema.yaml            #86版五笔方案
├─ keke_wubi_98.schema.yaml            #98版五笔方案
├─ keke_wubi_nc.schema.yaml            #新世纪版五笔方案
三套方案对应的主词典（librime 主词典必须放在根目录；只含头部）：
├─ keke_wubi_86.dict.yaml              #86版五笔入口主词典
├─ keke_wubi_98.dict.yaml              #98版五笔入口主词典
├─ keke_wubi_nc.dict.yaml              #新世纪版五笔入口主词典
可可五笔词典目录（由上面三本主词典导入）:
├─ keke_wubi_dict/
│  ├─ keke_wubi_86_common.dict.yaml    #86版五笔常用字
│  ├─ keke_wubi_98_common.dict.yaml    #98版五笔常用字
│  ├─ keke_wubi_nc_common.dict.yaml    #新世纪版五笔常用字
│  ├─ keke_wubi_86_system.dict.yaml    #86版五笔系统字词
│  ├─ keke_wubi_98_system.dict.yaml    #98版五笔系统字词
│  ├─ keke_wubi_nc_system.dict.yaml    #新世纪版五笔系统字词
│  ├─ keke_wubi_86_rare.dict.yaml      #86版五笔生僻字
│  ├─ keke_wubi_98_rare.dict.yaml      #98版五笔生僻字
│  ├─ keke_wubi_nc_rare.dict.yaml      #新世纪版五笔生僻字
│  ├─ keke_wubi_86_user.dict.yaml      #86版个人词库（建议只维护这三个 user 词库）
│  ├─ keke_wubi_98_user.dict.yaml      #98版个人词库
│  ├─ keke_wubi_nc_user.dict.yaml      #新世纪版个人词库
│  ├─ keke_wubi_global_symbols.dict.yaml	#可可特殊符号，z引导，如：zbd：常用标点；zys：圆圈数字等等
│  ├─ keke_wubi_global_pinyin.dict.yaml	#可可临时拼音，z引导，如：zkeke，输出 可可
│  └─ english_words.txt                #英文提示模式的词表（约 5.4 万词）
配色方案：
└─ weasel.custom.yaml               #Windows默认配色方案，近似复刻可可皮肤
└─ squirrel.custom.yaml             #MacOS默认配色方案，近似复刻可可皮肤
脚本：
├─ lua/                             #lua脚本目录（新Rime版本的脚本都放在此处）
│  ├─keke_wubi_command_translator.lua	#命令翻译器，输入 rmb888.88 输出 捌佰捌拾捌元捌角捌分；或 help、time、date、week等
│  ├─ keke_wubi_shift_modes.lua        #左右 Shift 双模式：左=单字母上屏，右=英文提示
│  ├─ keke_wubi_english_hint.lua       #英文提示模式的翻译器
│  ├─ keke_en_dict.lua                 #英文词表共享模块（上面两个脚本共用）
│  ├─ keke_wubi_en_mode_filter.lua     #英文模式下隐藏中文候选
│  ├─ keke_wubi_fuzzy_z.lua            #万能 Z：默认禁用，F4 打开；配合下面的 .idx 索引
│  ├─ keke_fuzzy_z_86.idx              #86万能 Z 的二进制索引
│  ├─ keke_fuzzy_z_98.idx              #98万能 Z 的二进制索引
│  ├─ keke_fuzzy_z_nc.idx              #新世纪万能 Z 的二进制索引	
│  ├─ keke_wubi_char_prior.lua         #单字在前脚本，修选框里“单字在前”
│  ├─ keke_wubi_char_only.lua          #仅单字脚本，修选框里“仅单字”，单字派用这个功能
│  ├─ keke_wubi_length_filter.lua      #设置第几码开始提示后续编码的脚本
│  ├─ keke_wubi_charset_filter.lua     #过滤通用规范汉字表8105字的脚本
工具：
├─ tools/
│  └─ keke_wubi_update_MacOS.command    #可可五笔MacOS自动更新脚本，可自动下载本仓库里的所有文件到Rime目录，下同
│  └─ keke_wubi_update_Windows.bat      #可可五笔Windows自动更新脚本
│  └─ gen_fuzzy_idx.bat             #用户修改common/system/rare这三个词典的 dict.yaml 之后都要重新制作索引文件并重新部署
│  └─ gen_fuzzy_idx.ps1             #同上，Win一键脚本
│  └─ gen_fuzzy_idx.py              #同上，Mac或Linux的Python脚本
│  └─ IdxPythonCommand.txt          #各平台用Python脚本的命令
图标：
├─ img/                             #自定义图标（目前仅windows平台可用）
   └─ en.ico                        #英文状态图标
   └─ zh.ico                        #中文状态图标
   └─ ban.ico                       #半角标点图标
   └─ quan.ico                      #全角标点图标
