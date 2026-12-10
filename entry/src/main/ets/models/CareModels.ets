import type { Moment } from './CompanionModels';

export class CarePreferences {
  enabled: boolean = true;
  mode: string = 'off';
  dailyLimit: number = 2;
  idleHours: number = 24;
}

export interface CareSource {
  id: string;
  kind: string;
  text: string;
  createdAt: number;
}

export class CareTopic {
  id: string = '';
  kind: string = '';
  title: string = '';
  sources: CareSource[] = [];
  status: string = '活跃';
  disabled: boolean = false;
  eventAt: number = 0;
  keyword: string = '';
  sensitive: boolean = false;
  completed: boolean = false;
}

// Cards and source snippets are transient. Only CareState is persisted.
export class CareCardData {
  kind: string = '';
  id: string = '';
  title: string = '';
  lead: string = '';
  reason: string = '';
  query: string = '';
  moment?: Moment;
  firstSearch: boolean = false;
  day: string = '';
  partnerId: string = '';
}

export class CareHistory {
  id: string = '';
  shownDay: string = '';
  until: number = 0;
  declines: number = 0;
  disabled: boolean = false;
  completed: boolean = false;
  query: string = '';
}

export class CareState {
  version: number = 1;
  prefs: CarePreferences = new CarePreferences();
  day: string = '';
  localCount: number = 0;
  searches: number = 0;
  greeted: string[] = [];
  anniversaryShown: boolean = false;
  quotaBlocked: boolean = false;
  notedSearch: boolean = false;
  history: CareHistory[] = [];
}
