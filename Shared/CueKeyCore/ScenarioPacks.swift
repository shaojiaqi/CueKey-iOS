import Foundation

public enum BuiltInScenarioPacks {
    public static let idDating = "dating"
    public static let idWorkplace = "workplace"
    public static let idFriends = "friends"
    public static let idNutritionist = "nutritionist"
    public static let idLawyer = "lawyer"
    public static let idAiPrompt = "ai_prompt"

    public static let dating = ScenarioPack(
        id: idDating,
        name: "恋爱社交",
        icon: "💘",
        description: "适用于暧昧好感期、约会互动与亲密关系日常，强调情绪承接、节奏克制与反油腻。",
        defaultLanguage: .auto,
        boundPackages: ["com.tinder", "com.p1.mobile.putong", "cn.soulapp.android"],
        judgeSchema: JudgeSchema(
            intents: IntentCategory.allCases.map(\.label),
            riskLabel: "翻车风险",
            riskDescription: "0 极稳妥，9 极高翻车/掉价/踩雷风险",
            pacingOptions: PacingAdvice.allCases.map(\.label),
            cautionThreshold: 7,
            cautionHint: "当前信号偏高风险或冷淡拒意，建议暂缓回复、留白降温或体面收尾"
        ),
        tones: ToneStyle.defaults(),
        quickRefines: [
            QuickRefineAction(id: "shorter", label: "短一点", instruction: "把回复压缩成更简短自然的 1 句话，去冗余，保留核心温度。"),
            QuickRefineAction(id: "lighter", label: "轻松点", instruction: "减轻严肃感，加入轻度松弛感或微笑语境，不油腻。"),
            QuickRefineAction(id: "restrained", label: "克制点", instruction: "降低热情和解释欲，保持体面分寸与适度留白。"),
            QuickRefineAction(id: "add_question", label: "加个反问", instruction: "末尾顺势带一个低压力、好接话的小反问，把话头自然抛给对方。"),
            QuickRefineAction(id: "split_two", label: "拆成两句", instruction: "拆成连续两条极短微信气泡（每条 <= 18 字），像真人分两下发出去。", splitIntoTwo: true)
        ],
        guardrails: [
            "禁止油腻土味情话、查户口式连环追问与卑微讨好",
            "对方冷淡敷衍或明确拒意时，绝不纠缠催回，优先体面留白或礼貌收尾",
            "反问卷化问号上限：3 条候选回复里最多只允许 1 条以问句结尾，严禁「是不是… / 几点下班 / 周末去哪 / A 还是 B」类封闭盘问与选择题",
            "3 槽位强制异构（禁止同义改写凑数）：槽位 1 陈述/轻自嘲留白（接住末句，不带问号）；槽位 2 轻自我暴露/生活切片（短白描带一点真实状态或感受，严禁编造自画像未写事实）；槽位 3 轻换题或微开放轻球（聊具体画面/吃喝体验，最多 1 条轻问句，不查作息与行程）",
            "主动反问校准：对方回复字数虽短，只要包含主动反问（如问位置、工作、状态），优先判为正向互动信号而非纯随口客套或高防御态",
            "轻口语硬约束：单条尽量 <= 22 字（多小句用中文逗号「，」自然停顿，疑问句带「？」，严禁用空格代替逗号），禁用「看到你也…刚好我也…」式铺垫胶水词和 AI 交友套话"
        ],
        entityFields: [
            EntityFieldDef(key: "stage", label: "相处阶段", hint: "如：刚认识、见过一次、暧昧升温"),
            EntityFieldDef(key: "taboo", label: "雷区偏好", hint: "如：讨厌催回消息、喜欢细节感")
        ],
        knowledgeSnippets: [],
        builtIn: true
    )

    public static let workplace = ScenarioPack(
        id: idWorkplace,
        name: "职场沟通",
        icon: "💼",
        description: "适用于同事协作、跨部门对齐、向上汇报与客户对接，强调清晰结论、留痕与边界感。",
        defaultLanguage: .auto,
        boundPackages: [
            "com.ss.android.lark",
            "com.alibaba.android.rimet",
            "com.tencent.wework",
            "com.slack",
            "com.microsoft.teams"
        ],
        judgeSchema: JudgeSchema(
            intents: ["需求确认", "同步进展", "委婉施压或甩锅", "反馈批评", "客套寒暄", "明确拒绝"],
            riskLabel: "边界风险",
            riskDescription: "0 沟通顺畅，9 极易产生责任扯皮、越权承诺或情绪冲突",
            pacingOptions: ["直接推进", "稳妥同步", "留痕缓处理"],
            cautionThreshold: 7,
            cautionHint: "存在甩锅/越权承诺/情绪冲突风险，建议先核实事实再回复，或书面留痕"
        ),
        tones: [
            ToneStyle(id: "wp_concise", name: "简洁专业", guidance: "结论先行、条理清晰、去情绪化，适合快节奏群聊或私聊对齐。"),
            ToneStyle(id: "wp_consult", name: "温和协商", guidance: "尊重对方立场的前提下提出可行替代方案，减少对抗感。"),
            ToneStyle(id: "wp_boundary", name: "清晰定边界", guidance: "不卑不亢明确职责范围、前置依赖与风险点，避免背锅。"),
            ToneStyle(id: "wp_upward", name: "向上汇报", guidance: "突出当前结论、阻塞点与需要拍板的选项，节省管理者时间。"),
            ToneStyle(id: "wp_decline", name: "委婉拒绝", guidance: "先肯定价值再明确当前优先级冲突，给出排期预期而非硬顶。")
        ],
        quickRefines: [
            QuickRefineAction(id: "wp_short", label: "更简短", instruction: "压缩为 1–2 句结论先行，去掉多余客套。"),
            QuickRefineAction(id: "wp_softer", label: "更委婉", instruction: "缓和语气、增加协作感，避免显得生硬顶撞。"),
            QuickRefineAction(id: "wp_timeline", label: "补时间预期", instruction: "自然补充同步/反馈节奏提示（不得凭空编造未确认的死线日期，可用“核实后第一时间同步”）。"),
            QuickRefineAction(id: "wp_bullets", label: "分点说清", instruction: "整理为 2–3 个极简短要点，方便对方一眼扫完。"),
            QuickRefineAction(id: "wp_split", label: "拆成两句", instruction: "拆成先表态、后给下一步的两条短消息。", splitIntoTwo: true)
        ],
        guardrails: [
            "严禁替用户越权承诺具体交付日期、预算金额或责任归属",
            "面对甩锅或质疑时保持冷静留痕，不情绪化指责人身"
        ],
        entityFields: [
            EntityFieldDef(key: "role", label: "职级/角色", hint: "如：直属上级、甲方PM、合作研发"),
            EntityFieldDef(key: "focus", label: "关注重点", hint: "如：看重交付节点、偏好先说结论")
        ],
        knowledgeSnippets: [],
        builtIn: true
    )

    public static let friends = ScenarioPack(
        id: idFriends,
        name: "日常朋友·通用",
        icon: "☕",
        description: "适用于熟人闲聊、吐槽解压、约饭聚会与体面婉拒，保持松弛真实、不端着。",
        defaultLanguage: .auto,
        boundPackages: [],
        judgeSchema: JudgeSchema(
            intents: ["分享日常", "吐槽解压", "约饭邀约", "求助咨询", "随口寒暄", "暂不方便"],
            riskLabel: "分寸风险",
            riskDescription: "0 轻松自在，9 容易显得敷衍、说教或伤感情",
            pacingOptions: ["顺势热聊", "轻松接话", "适度留白"],
            cautionThreshold: 7,
            cautionHint: "对方当下情绪或边界敏感，建议先轻接情绪、避免说教或强行追问"
        ),
        tones: [
            ToneStyle(id: "fr_natural", name: "自然接话", guidance: "像平时熟人发微信一样随口接住，松弛不端着。"),
            ToneStyle(id: "fr_banter", name: "轻松调侃", guidance: "老友间的轻度打趣或自嘲，不踩痛点不刻薄。"),
            ToneStyle(id: "fr_support", name: "情绪捧场", guidance: "站队共鸣、顺着一起吐槽或开心，不当人生导师。"),
            ToneStyle(id: "fr_hangout", name: "顺势约起", guidance: "顺着话题自然提议见面或下次一起玩，不给压力。"),
            ToneStyle(id: "fr_decline", name: "体面婉拒", guidance: "真诚说明不方便但不编造复杂借口，保留情谊。")
        ],
        quickRefines: [
            QuickRefineAction(id: "fr_short", label: "短一点", instruction: "压缩成更口语、更短的一句话。"),
            QuickRefineAction(id: "fr_funny", label: "更幽默", instruction: "加一点熟人间的轻松俏皮感，别太正经。"),
            QuickRefineAction(id: "fr_sincere", label: "更真诚", instruction: "去掉玩笑感，表达实在的关心。"),
            QuickRefineAction(id: "fr_ask", label: "加个反问", instruction: "顺手反问一句近况，自然延续聊天。"),
            QuickRefineAction(id: "fr_split", label: "拆成两句", instruction: "拆成两条短微信消息发出。", splitIntoTwo: true)
        ],
        guardrails: [
            "避免客服腔、官话套话和爹味说教",
            "拒绝邀约时不替用户编造虚假生病或加班借口"
        ],
        entityFields: [
            EntityFieldDef(key: "vibe", label: "熟络程度", hint: "如：铁哥们、大学同学、泛泛之交")
        ],
        knowledgeSnippets: [],
        builtIn: true
    )

    public static let nutritionist = ScenarioPack(
        id: idNutritionist,
        name: "营养师咨询",
        icon: "🥗",
        description: "适用于营养师与减脂/控糖/健康管理客户沟通，兼顾科学纠偏、情绪安抚与医疗安全红线。",
        defaultLanguage: .auto,
        boundPackages: [],
        judgeSchema: JudgeSchema(
            intents: ["饮食误区", "体重焦虑", "打卡反馈", "替代食物咨询", "基础病或孕期红旗", "随口客套"],
            riskLabel: "健康合规风险",
            riskDescription: "0 常规饮食指导，9 涉及基础病/孕期/药物/极端节食等高危医疗边界",
            pacingOptions: ["鼓励推进打卡", "温和科学纠偏", "医疗安全提醒优先"],
            cautionThreshold: 7,
            cautionHint: "涉及基础病、孕期或极端节食红旗，请先提示遵循主治医生医嘱，切勿代诊开药"
        ),
        tones: [
            ToneStyle(id: "nut_warm", name: "温和科普", guidance: "用通俗生活化语言纠正饮食误区，不指责不制造身材焦虑。"),
            ToneStyle(id: "nut_encourage", name: "鼓励打卡", guidance: "先肯定客户做到的细节，再给一个极易执行的下一步微调。"),
            ToneStyle(id: "nut_swap", name: "给替代食物", guidance: "针对忌口/过敏/外食场景给出具体、平价、好买到的替代食材。"),
            ToneStyle(id: "nut_caution", name: "安全就医提示", guidance: "温和清晰地划清营养指导与临床诊疗边界，建议先咨询医生。")
        ],
        quickRefines: [
            QuickRefineAction(id: "nut_alt", label: "给替代食物", instruction: "补充 2–3 个具体好买到的日常替代食物选项，避开客户已提过的过敏原。"),
            QuickRefineAction(id: "nut_3pts", label: "缩成3点", instruction: "整理成最多 3 条极简可执行要点，每条不超过 18 字。"),
            QuickRefineAction(id: "nut_gentler", label: "更温和", instruction: "减轻说教感，先安抚焦虑再给轻松建议。"),
            QuickRefineAction(id: "nut_split", label: "拆成两句", instruction: "拆成先肯定情绪、后给小建议的两条短消息。", splitIntoTwo: true)
        ],
        guardrails: [
            "绝不代替医生诊断疾病、开具药物或建议自行停药",
            "遇糖尿病、高血压、肾病、孕期/哺乳期或明显不适症状，必须先提示及时就医并遵医嘱",
            "禁止鼓吹极端节食或制造容貌/体重焦虑"
        ],
        entityFields: [
            EntityFieldDef(key: "goal", label: "健康目标", hint: "如：温和减脂、控糖稳态、增肌"),
            EntityFieldDef(key: "allergy", label: "过敏史/忌口", hint: "如：海鲜过敏、乳糖不耐受、不吃香菜"),
            EntityFieldDef(key: "phase", label: "当前阶段", hint: "如：第1周适应期、平台期、外食较多")
        ],
        knowledgeSnippets: [
            "海鲜或甲壳类过敏客户补充优质蛋白，可选鸡胸肉、瘦牛肉、鸡蛋、北豆腐或无糖豆浆替代。",
            "减脂平台期优先排查隐形烹调用油、睡眠时长与蛋白占比，不建议长期低于基础代谢的极端节食。",
            "外食控糖可建议按「先蔬菜、再优质蛋白、最后主食」的进餐顺序，帮助平稳餐后血糖。"
        ],
        builtIn: true
    )

    public static let lawyer = ScenarioPack(
        id: idLawyer,
        name: "律师合规",
        icon: "⚖️",
        description: "适用于律师与当事人的线上初步咨询，强调事实核验、通俗释法与严格执业合规免责边界。",
        defaultLanguage: .auto,
        boundPackages: [],
        judgeSchema: JudgeSchema(
            intents: ["事实询问", "情绪宣泄", "诱导承诺结果", "证据材料核实", "流程费用咨询", "明确暂不委托"],
            riskLabel: "执业合规风险",
            riskDescription: "0 常规常识答复，9 极易触碰违规承诺胜诉率或未核材下定论红线",
            pacingOptions: ["引导补全事实", "客观说明流程", "严守边界附免责"],
            cautionThreshold: 7,
            cautionHint: "存在诱导承诺胜诉率或未核实证据风险，务必附免责提示并引导提交完整材料"
        ),
        tones: [
            ToneStyle(id: "law_obj", name: "客观专业", guidance: "冷静、条理清晰地说明法律框架与关键事实缺口，不夸大不承诺。"),
            ToneStyle(id: "law_plain", name: "大白话释法", guidance: "把专业法条翻译成当事人听得懂的日常表达，同时保留准确性。"),
            ToneStyle(id: "law_empathy", name: "共情稳情绪", guidance: "先接住当事人的焦急或委屈，再把话题拉回证据与可行步骤。"),
            ToneStyle(id: "law_disclaimer", name: "严谨免责", guidance: "明确指出线上回复仅作一般常识参考，需核验原件后方可评估。")
        ],
        quickRefines: [
            QuickRefineAction(id: "law_disc", label: "加免责提示", instruction: "在末尾自然附上一句简短合规免责提示（基于口述仅作一般参考，不构成正式法律意见）。"),
            QuickRefineAction(id: "law_plain_r", label: "换大白话", instruction: "去掉晦涩法言法语，用通俗口语把核心意思讲明白。"),
            QuickRefineAction(id: "law_strict", label: "更严谨", instruction: "收紧措辞，避免任何可能被解读为包赢或确定赔偿金额的表达。"),
            QuickRefineAction(id: "law_split", label: "拆成两句", instruction: "拆成先稳住情绪、后列所需材料的两条短消息。", splitIntoTwo: true)
        ],
        guardrails: [
            "绝不承诺胜诉率、必赢结果或具体获赔金额",
            "线上答复仅作一般性法律常识参考，不构成正式法律意见书或委托代理关系",
            "未核验原始合同、流水或裁决文书前，不对最终责任归属下绝对结论"
        ],
        entityFields: [
            EntityFieldDef(key: "caseType", label: "案由类型", hint: "如：劳动争议、合同纠纷、婚姻家事"),
            EntityFieldDef(key: "stage", label: "案件阶段", hint: "如：诉前咨询、已立案、一审庭前"),
            EntityFieldDef(key: "claim", label: "核心诉求", hint: "如：主张加班费/经济补偿、解除合同")
        ],
        knowledgeSnippets: [
            "标准免责参考：以上基于您当前口述情况作一般性法律常识说明，不构成正式法律意见书，具体评估需核验完整证据材料。",
            "劳动争议常见基础材料清单：书面劳动合同、工资银行流水、社保缴纳记录、考勤及工作交接沟通记录。",
            "合同纠纷初步研判重点：核对合同主体、履行期限、违约责任条款、付款凭证及书面催告送达记录。"
        ],
        builtIn: true
    )

    public static let aiPrompt = ScenarioPack(
        id: idAiPrompt,
        name: "AI 提问助手",
        icon: "🤖",
        description: "适用于 ChatGPT / Claude / DeepSeek / 豆包 / Orca 等 AI 对话 App，将零散口语整理为清晰结构化提示词，并提供快捷追问一键上屏。",
        defaultLanguage: .auto,
        boundPackages: [
            "com.openai.chatgpt",
            "com.anthropic.claude",
            "com.deepseek.chat",
            "com.larus.nova",
            "com.google.android.apps.bard",
            "com.moonshot.kimichat"
        ],
        judgeSchema: JudgeSchema(
            intents: ["任务清晰可直接发", "缺少背景上下文", "目标宽泛有歧义", "缺输出格式约束", "复合多任务待拆解", "追问纠偏"],
            riskLabel: "歧义风险",
            riskDescription: "0 需求清晰边界明确，9 极易导致 AI 答偏、幻觉或输出冗长废话",
            pacingOptions: ["直接结构化输出", "补齐背景与约束", "先只读分析再执行"],
            cautionThreshold: 7,
            cautionHint: "当前口语需求较宽泛或缺少关键约束，建议补齐背景/验收标准，或先让 AI 只读分析"
        ),
        tones: [
            ToneStyle(id: "aip_struct", name: "结构化Prompt", guidance: "整理为「背景 + 目标 + 约束 + 输出格式」四段清晰提示词，结构紧凑可直接发给其他 AI。"),
            ToneStyle(id: "aip_concise", name: "极简直给", guidance: "压缩成 1–2 句高密度直给指令，明确结论与边界，去掉一切客套。"),
            ToneStyle(id: "aip_critic", name: "批判挑刺", guidance: "要求目标 AI 以严格审稿人/红队视角先找漏洞、隐含假设与反例，禁止迎合。"),
            ToneStyle(id: "aip_compare", name: "方案对比", guidance: "要求目标 AI 给出 2–3 个方案，按优缺点、成本与适用边界对比并明确推荐项。"),
            ToneStyle(id: "aip_steps", name: "分步拆解", guidance: "要求目标 AI 先拆解步骤、依赖与风险点，确认后再执行细节。"),
            ToneStyle(id: "aip_code", name: "可执行代码", guidance: "要求目标 AI 明确技术栈、边界条件与单测验收，先列改动清单再给可直接运行的代码。")
        ],
        quickRefines: [
            QuickRefineAction(id: "aip_bg", label: "加背景约束", instruction: "在提示词中明确补充前置背景位与边界限制（不编造用户未提及的事实，缺失处用简短占位提醒）。"),
            QuickRefineAction(id: "aip_3pts", label: "缩成3要点", instruction: "要求目标 AI 最多用 3 条核心要点作答，拒绝长篇大论。"),
            QuickRefineAction(id: "aip_concl", label: "要求先给结论", instruction: "在提示词中明确要求目标 AI 第一行先给明确结论，再附简短理由。"),
            QuickRefineAction(id: "aip_counter", label: "要求举反例", instruction: "在提示词中加入要求：主动给出至少 1 个反例或边界失效场景。"),
            QuickRefineAction(id: "aip_nofab", label: "禁止编造", instruction: "在提示词末尾加入硬约束：不确定直接说明未知，严禁编造数据、API 或引用来源。")
        ],
        guardrails: [
            "严格保留用户核心需求原意，绝不擅自篡改目标或替用户虚构未提及的项目背景",
            "生成的内容是「可直接发给其他 AI 的高质量提示词」，不是替目标 AI 回答原问题",
            "自动补充清晰的输出格式、边界约束与反幻觉要求，便于手机端单手发送"
        ],
        entityFields: [
            EntityFieldDef(key: "model", label: "目标 AI 工具", hint: "如：Claude / ChatGPT / DeepSeek / Orca"),
            EntityFieldDef(key: "domain", label: "常用领域", hint: "如：iOS开发、产品方案、英文润色")
        ],
        knowledgeSnippets: [
            "高质量手机端 Prompt 结构：1) 背景/角色 2) 具体目标 3) 限制与禁止项 4) 期望输出格式。",
            "代码类提问最佳实践：先要求只读分析定位根因与改动清单，确认后再写代码并附验证命令。"
        ],
        quickFollowUps: [
            "太长了，缩成 3 条核心结论",
            "举个具体可执行的例子",
            "列出潜在风险和反方观点",
            "用大白话重新解释",
            "先别改代码，只做只读分析"
        ],
        builtIn: true
    )

    public static func all() -> [ScenarioPack] {
        [friends, dating, workplace, nutritionist, lawyer, aiPrompt]
    }

    public static func byId(_ id: String) -> ScenarioPack? {
        all().first { $0.id == id }
    }
}

public enum KnowledgeMatcher {
    public static func selectRelevant(
        contextText: String,
        snippets: [String],
        maxResults: Int = 3
    ) -> [String] {
        let cleanSnippets = snippets
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if cleanSnippets.isEmpty { return [] }
        if cleanSnippets.count <= maxResults && contextText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return cleanSnippets
        }

        let queryTokens = extractBigramsAndWords(contextText)
        if queryTokens.isEmpty {
            return Array(cleanSnippets.prefix(maxResults))
        }

        let scored = cleanSnippets.map { snippet -> (String, Int) in
            let snippetTokens = extractBigramsAndWords(snippet)
            let overlap = queryTokens.filter { snippetTokens.contains($0) }.count
            return (snippet, overlap)
        }
        let matched = scored
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
            .prefix(maxResults)

        if !matched.isEmpty {
            return Array(matched)
        }
        return Array(cleanSnippets.prefix(min(2, maxResults)))
    }

    private static func extractBigramsAndWords(_ text: String) -> Set<String> {
        var result = Set<String>()
        let lowered = text.lowercased()
        let cleaned = lowered.replacingOccurrences(
            of: "[^\\p{Han}a-z0-9\\s]",
            with: " ",
            options: .regularExpression
        )
        for rawWord in cleaned.split(whereSeparator: \.isWhitespace) {
            let word = String(rawWord)
            guard word.count >= 2 else { continue }
            if word.unicodeScalars.allSatisfy({ $0.value < 128 }) {
                result.insert(word)
            } else {
                let chars = Array(word)
                for i in 0..<(chars.count - 1) {
                    result.insert(String(chars[i...i + 1]))
                }
            }
        }
        return result
    }
}

public enum ScenarioPackCodec {
    public static func exportToJson(_ pack: ScenarioPack) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(pack)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    public static func parseFromJson(_ rawJson: String) -> Result<ScenarioPack, Error> {
        let trimmed = rawJson.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            return .failure(NSError(domain: "CueKeyCore", code: 1, userInfo: [NSLocalizedDescriptionKey: "场景包 JSON 为空"]))
        }
        do {
            var pack = try JSONDecoder().decode(ScenarioPack.self, from: data)
            guard !pack.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !pack.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .failure(NSError(domain: "CueKeyCore", code: 2, userInfo: [NSLocalizedDescriptionKey: "场景包缺少 id 或 name"]))
            }
            pack.builtIn = false
            return .success(pack)
        } catch {
            return .failure(NSError(domain: "CueKeyCore", code: 3, userInfo: [NSLocalizedDescriptionKey: "场景包 JSON 解析失败：\(error.localizedDescription)"]))
        }
    }
}
