// SPDX-License-Identifier: AGPL-3.0-or-later

export interface PromptMemoryItem {
  kind: string;
  createdAt: number;
  text: string;
}

export interface CompanionPromptInput {
  partnerName: string;
  partnerPrompt: string;
  // These flags apply to the user message being answered.
  hasRecallMoment: boolean;
  hasSharedMemory: boolean;
  hasCareQuote?: boolean;
  hasImage: boolean;
  hasHistoricalRecall?: boolean;
  hasHistoricalSharedMemory?: boolean;
  hasHistoricalCareQuote?: boolean;
  contextSummary: string;
  rollingSummary?: string;
  recalledMemories: PromptMemoryItem[];
  now: number;
}
