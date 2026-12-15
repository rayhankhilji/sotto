"""Heuristic pattern coding for showcase prompts.
Usage: python3 code_patterns.py showcase.jsonl > pattern_counts.json
Sets: A = build-brief starter prompts; B = authentic follow-up step prompts
(excludes the templated 'Implement this next project iteration...' summaries and
setup boilerplate). Regexes are deliberately conservative; counts are lower bounds
for fuzzy patterns and were spot-checked by hand (see prompt-patterns.md)."""
import json,re,sys,collections
TEMPL=('Implement this next project iteration','Complete the project with this final pass')
P={
 'outcome_first': r'^\W*(?:@\w+\s+|\$\w+\s+)?(?:please\s+)?(?:build|create|make|generate|design|plan and implement|use [^.]{0,60}?to (?:build|make|explore|design)|construct|render|show me)\b',
 'named_artifact': r'(?:[Bb]uild|[Cc]reate|called|[Mm]ake)\s+(?:the\s+)?[“"]?[A-Z][\w’\'&-]+(?:\s[A-Z][\w’\'&-]+)*(?:,[”"]|[”"]?,)',
 'first_person_experience': r'\b(?:I want|I’d like|I\'d like|I’m imagining|I\'m imagining|Let me|I should be able|I can|I want to feel|so I can)\b',
 'feeling_target': r'\b(?:feel(?:s|ing)? like|should feel|feel(?:s)? (?:natural|grounded|satisfying|powerful|alive|magical|immersive|cozy|worth)|atmosphere|mood|vibe)\b',
 'sensory_light': r'\b(?:sun(?:light|set|rise|beam)?|dusk|dawn|afternoon|evening|morning|night|shadow|glow|luminous|reflect\w*|light shafts?|caustic\w*|haze|fog|candle|lamp)\b',
 'sensory_material': r'\b(?:brass|oak|marble|stone|glass|timber|wood(?:en)?|copper|brick|porcelain|ceramic|leather|steel|chrome|vinyl|plaster|limestone|clay|fabric|silk|tile[sd]?|moss|enamel|gingham|velvet|paper)\b',
 'sensory_sound': r'\b(?:sound\w*|hear|music|crackle|hum|footsteps|audio|tone|soundscape|laughing|pop\b|gong|bell)\b',
 'colour_palette': r'\b(?:red|blue|yellow|green|orange|pink|violet|purple|cyan|ivory|cream|ochre|terracotta|teal|turquoise|ultramarine|cobalt|coral|amber|mint|slate|charcoal|gold(?:en)?|navy|oxblood|vermilion|sage)\b',
 'negative_constraint': r'(?:\bDo not\b|\bDon’t\b|\bDon\'t\b|\bNever\b|\bAvoid\b|(?:^|[.:]\s+)No\s+\w+|\bwithout\b)',
 'contrastive_scope': r'(?:\brather than\b|\binstead of\b|\bnot (?:a|an|just|another|the)\b|\b, not\b|\bover a\b)',
 'verification': r'\b(?:verify|verified|validate|test(?:s|ing)?|check(?:s)?|playtest\w*|play through|run (?:build|lint|the production build)|lint|no console errors|smoke|QA|inspect the rendered|watch (?:it|each|two))\b',
 'explicit_quality_bar': r'(?:\bshould be (?:just )?as \w+ as\b|\bThe (?:result|final experience|page|whole \w+) should\b|\bQuality Bar\b|\b\d+% accuracy\b|>=\s*\d+ ?FPS|\bTarget >=|\bshould (?:communicate|look|read|remain|work|feel)\b)',
 'method_hint': r'\b(?:procedural\w*|bake\w*|in code|from first principles|Blender|path[- ]trac\w*|simulat\w*|deterministic|instanc\w*|shader\w*|WebGPU|WebGL|Three\.js|React Three Fiber|Metal|Cycles|import map|lightweight approximations?)\b',
 'research_or_reference': r'\b(?:study real|reference\w*|photograph\w*|inspired by|inspiration|research\w*|sources?\b|attached|concept art|north star|the mockup|published (?:timetables|dimensions)|floor plan|tutorial)\b',
 'mockup_or_concept_first': r'\b(?:first (?:generate|use \$?imagegen)|start by (?:generating|creating)|before building|generate (?:a |five |a few |several )?(?:concept|mockup)|concept images?|mockup)\b',
 'scope_priority': r'\b(?:focus on|prioriti[sz]e|keep (?:it|the \w+) (?:simple|small|focused)|start with|begin with|vertical slice|small enough|rather than (?:every|reproducing)|keep the rest|only the|core)\b',
 'platform_constraint': r'\b(?:single self-contained|offline|no external|no backend|local(?:ly)? (?:storage|cart|persistence)|localStorage|runs? (?:entirely |locally )?in the browser|without a built-in application server|no (?:real )?(?:payment|checkout)|Cloudflare|D1|R2|Sites)\b',
 'accessibility_responsive': r'\b(?:reduced motion|reduced-motion|keyboard|touch|mobile|responsive|accessib\w*|screen sizes?|narrow (?:screen|phone)|phone)\b',
 'truthfulness_guard': r'\b(?:do not (?:invent|fabricate|claim|imply|publish)|grounded in facts|real (?:name|resources)|verify|honest|accurate(?:ly)?|evidence-based|don’t invent)\b',
 'creative_autonomy': r'\b(?:you decide|creative freedom|surprise me|make creative decisions|take creative ownership|complete creative|let your identity|invent)\b',
 'iterate_or_self_critique': r'\b(?:iterate\w*|critique your own|refine (?:it )?until|keep iterating|watch each cut|until (?:it|the)|set_goal|ongoing goal|do another pass|don’t stop until)\b',
 'ask_or_plan_first': r'\b(?:ask me questions|put together a plan|plan and implement|plan\b)',
 'persona_role': r'\b(?:you are an?|act as|as an expert|you\'re an?|you’re an?|world-class|senior engineer)\b',
 'tool_or_skill_mention': r'(?:@[\w-]+|\$\w+|\bskill\b|\bImageGen\b|image generation|imagegen|Computer Use|Playwright)',
 'superlative_hype': r'\b(?:most|stunning|gorgeous|breathtaking|extraordinary|exceptional|spectacular|astonishing|incredibl\w*|unforgettable|irresistible|absolutely|ultimate|beautiful(?:ly)?)\b',
 'numbers_quantities': r'\b\d+(?:[.,]\d+)?(?:\s?(?:cm|px|s|seconds?|minutes?|%|x|×|MB|K|FPS|levels?|pieces?|products?|planets?|exhibits?|courses?|columns?))?\b',
 'preserve_existing': r'\b(?:keep|preserve|without (?:changing|losing|removing|discarding|sacrificing)|while keeping|leave the|unchanged|intact)\b',
 'observed_problem': r'(?:\bstill (?:looks|feels)\b|\blooks? (?:wrong|too|generic)|\bfeels? too\b|\bI can see the same\b|\brepeat\b|\bis not very\b|\bget(?:s)? blurry\b|\bare lagging\b|\bcuts? through\b|\bseem to float\b|\btedious\b|\btoo (?:short|bland|simple|familiar|much)\b)',
 'controlled_comparison': r'\b(?:both ways|held fixed|same (?:viewpoint|camera|height|spot|landmark)|compare|with and without|before and after|side by side)\b',
}
FLAGS=re.I|re.M
CASE_SENSITIVE={'named_artifact'}
def code(t):
    out={}
    for k,rx in P.items():
        f=re.M if k in CASE_SENSITIVE else FLAGS
        out[k]=len(re.findall(rx,t,f))
    out['markdown_structure']=int(bool(re.search(r'^\s*(?:#{2,4}\s|- |\d+\.\s|[A-Z][\w /&-]{2,30}:\s*$|(?:Scenario|Art direction|Hero|Design direction|Page and signature interaction):)',t,re.M)))
    out['words']=len(t.split())
    return out
R=[json.loads(l) for l in open(sys.argv[1])]
A=[(r['slug'],r['starter_prompt'],r) for r in R if r['starter_prompt_kind']=='build_brief']
B=[]
for r in R:
    for s in r['steps']:
        for p in s['prompts']:
            if r['starter_prompt'] and p.strip()==r['starter_prompt'].strip(): continue
            if p.startswith(TEMPL): continue
            B.append((r['slug'],p,r))
res={}
for name,S in (('A_starters',A),('B_followups',B)):
    cnt=collections.Counter(); ex=collections.defaultdict(list)
    for slug,t,r in S:
        c=code(t)
        for k,v in c.items():
            if k=='words': continue
            if v: cnt[k]+=1; ex[k].append(slug)
    res[name]={'n':len(S),'prompts_with_pattern':dict(cnt.most_common()),'examples':{k:v[:12] for k,v in ex.items()}}
# by model family for starters
fam=collections.defaultdict(lambda:collections.Counter()); famn=collections.Counter(); famw=collections.defaultdict(list)
for slug,t,r in A:
    m=(r['models'] or ['unlisted'])[0]
    famn[m]+=1; famw[m].append(len(t.split()))
    for k,v in code(t).items():
        if k!='words' and v: fam[m][k]+=1
res['A_by_primary_model']={m:{'n':famn[m],'median_words':sorted(famw[m])[len(famw[m])//2],'verification':fam[m]['verification'],'negative_constraint':fam[m]['negative_constraint'],'first_person_experience':fam[m]['first_person_experience'],'markdown_structure':fam[m]['markdown_structure']} for m in famn}
json.dump(res,sys.stdout,indent=1)
