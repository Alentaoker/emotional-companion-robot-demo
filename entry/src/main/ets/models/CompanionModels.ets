export interface Partner {
  id: string;
  name: string;
  prompt: string;
  petId: number;
}

export interface Session {
  id: string;
  partnerId: string;
  title: string;
  updatedAt: number;
}

export interface Message {
  id: string;
  sessionId: string;
  role: string;
  content: string;
  createdAt: number;
  recallMomentId?: string;
  sharedMemoryText?: string;
  careQuote?: string;
}

export interface Moment {
  id: string;
  text: string;
  photoPath: string;
  createdAt: number;
}

export interface RecallContext {
  // Each list is ordered newest first.
  currentMessages: string[];
  recentMessages: string[];
  explicitMemories: string[];
}

export interface Memory {
  id: string;
  text: string;
  sourceId: string;
  createdAt: number;
}
