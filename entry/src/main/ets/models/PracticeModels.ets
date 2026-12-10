export interface PracticeTurn {
  user: string;
  reply: string;
}

export interface PracticeReview {
  observation: string;
  nextPhrase: string;
}

export interface PracticeSession {
  id: string;
  situation: string;
  goal: string;
  partner: string;
  intensity: string;
  status: string;
  draft: string;
  turns: PracticeTurn[];
  source?: string;
  review?: PracticeReview;
}

export interface PracticeHelp {
  direction: string;
  examples: string[];
}

export interface PracticePreset {
  id: string;
  title: string;
  situation: string;
  goal: string;
  partner: string;
}

export function isPracticeReview(review: PracticeReview): boolean {
  return !!review && typeof review.observation === 'string' && review.observation.trim() !== '' &&
    typeof review.nextPhrase === 'string' && review.nextPhrase.trim() !== '';
}

export const PRACTICE_EXAMPLE_SITUATION: string = '室友经常半夜洗澡，水声会吵到我睡觉。';
export const PRACTICE_EXAMPLE_GOAL: string = '希望室友在晚上十二点前洗完澡。';
export const PRACTICE_EXAMPLE_PARTNER: string = '室友';
export const PRACTICE_DEFAULT_INTENSITY: string = '有些坚持';

export const PRACTICE_PRESETS: PracticePreset[] = [
  {
    id: 'roommate',
    title: '室友作息',
    situation: PRACTICE_EXAMPLE_SITUATION,
    goal: PRACTICE_EXAMPLE_GOAL,
    partner: PRACTICE_EXAMPLE_PARTNER
  },
  {
    id: 'coworker',
    title: '同事催材料',
    situation: '同事催我先把一份材料发过去，但我还没核对完。',
    goal: '说明现在不能发未核对的材料，并约定核对后再发的时间。',
    partner: '同事'
  },
  {
    id: 'reschedule',
    title: '临时改约',
    situation: '亲近的人临时改了约好的见面时间，我已经为这次见面空出了那段时间。',
    goal: '说清临时改约对我的影响，并希望以后有变动时提前告诉我。',
    partner: '亲近的人'
  }
];

export function practiceIntensityNote(intensity: string): string {
  switch (intensity) {
    case '好商量':
      return '愿意听你的请求，合适时会明确调整。';
    case '比较难说话':
      return '更坚持原来的做法，可能暂时不同意。';
    default:
      return '愿意商量，但通常会先聊一个具体顾虑。';
  }
}

function isRoommateExample(session: PracticeSession): boolean {
  return session.situation === PRACTICE_EXAMPLE_SITUATION && session.goal === PRACTICE_EXAMPLE_GOAL &&
    session.partner === PRACTICE_EXAMPLE_PARTNER;
}

export function practiceHelp(session: PracticeSession): PracticeHelp {
  if (isRoommateExample(session)) {
    return {
      direction: session.turns.length === 0 ? '说清水声对你的影响，再提出你希望的时间。' :
        '先回应对方提到的困难，再说清你需要的休息时间。',
      examples: [
        '跟你商量一下，夜里水声会吵到我睡觉。能在十二点前洗完吗？',
        '水声会影响我休息，我希望你能在晚上十二点前洗完澡。',
        '我需要十二点之后安静一点。我们能一起想想怎么把洗澡时间提前吗？'
      ]
    };
  }
  return {
    direction: session.turns.length === 0 ? '先说清发生的事，再按你的练习目标提出一个具体请求。' :
      '选一个你最想说清的点，用自己的话提出具体请求。',
    examples: [
      '有件事我想跟你商量。你现在有空听我说一下吗？',
      '这件事对我挺重要的，我想先把我的想法说清楚。',
      '我想说说我希望怎么处理，也想听听你有什么顾虑。'
    ]
  };
}
