export type ToolArguments = Record<string, Object>;

export interface McpToolDefinition {
  name: string;
  description: string;
  inputSchemaJson: string;
}

export interface ToolOpResult {
  ok: boolean;
  detail: string;
  voiceSummary: string;
  expectsFollowUp: boolean;
}

export interface JarvisToolExecutor {
  execute(name: string, args: ToolArguments): Promise<ToolOpResult>;
}

export interface JarvisToolConfirmation {
  confirm(name: string, args: ToolArguments): Promise<boolean>;
}
