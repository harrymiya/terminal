import { requiresJarvisConfirmation } from '../JarvisPolicy';
import { JarvisToolConfirmation, JarvisToolExecutor, McpToolDefinition, ToolArguments, ToolOpResult } from './McpTool';

const SELECTOR_PROPERTIES: string = '"session_id":{"type":"string"},"session_index":{"type":"integer"},' +
  '"workspace_name":{"type":"string"},"workspace_path":{"type":"string"},"host_name":{"type":"string"},' +
  '"agent_name":{"type":"string"},"query":{"type":"string"}';
const SELECTOR_SCHEMA: string = `{"type":"object","properties":{${SELECTOR_PROPERTIES}}}`;

function definition(name: string, description: string, properties: string = SELECTOR_PROPERTIES,
  required: string = ''): McpToolDefinition {
  const requiredJson: string = required.length > 0 ? `,"required":[${required}]` : '';
  return {
    name,
    description,
    inputSchemaJson: `{"type":"object","properties":{${properties}}${requiredJson}}`
  };
}

const DEFINITIONS: McpToolDefinition[] = [
  definition('get_capabilities', '列出应用功能和可用工具。', '{}'),
  definition('manage_app_update', '检查 HarmonyOS HAP 更新并查看下载状态。', '"action":{"type":"string"}'),
  definition('run_terminal_command', '在指定终端主机上同步执行远程命令并返回退出码。', `${SELECTOR_PROPERTIES},"command":{"type":"string"},"timeout_ms":{"type":"integer"},"working_dir":{"type":"string"},"mode":{"type":"string"}`, '"command"'),
  definition('get_app_state', '读取主机、会话、同步和当前页面状态。', '{}'),
  definition('list_open_workspaces', '列出已打开的远程工作区会话。', '{}'),
  definition('select_host', '设置 Jarvis 远端模型使用的目标主机。', '"host_id":{"type":"string"},"host_index":{"type":"integer"},"host_name":{"type":"string"}'),
  definition('select_agent', '设置 Jarvis 远端模型使用的目标 Agent。', '"agent_id":{"type":"string"},"agent_name":{"type":"string"}'),
  definition('open_terminal', '按主机、路径和 Agent 打开或复用终端任务。', '"host_id":{"type":"string"},"host_name":{"type":"string"},"workspace_path":{"type":"string"},"workspace_name":{"type":"string"},"agent_command":{"type":"string"},"agent_name":{"type":"string"},"reuse_existing":{"type":"boolean"},"initial_command":{"type":"string"},"focus":{"type":"boolean"}'),
  definition('run_in_workspace', '在指定工作区同步运行命令。', `${SELECTOR_PROPERTIES},"text":{"type":"string"},"command":{"type":"string"},"press_enter":{"type":"boolean"},"timeout_ms":{"type":"integer"},"mode":{"type":"string"}`, '"text"'),
  definition('dispatch_task', '为指定工作区和 Agent 新建任务并发送用户需求。', '"host_id":{"type":"string"},"host_name":{"type":"string"},"workspace_path":{"type":"string"},"workspace_name":{"type":"string"},"agent_command":{"type":"string"},"agent_name":{"type":"string"},"task":{"type":"string"},"prompt":{"type":"string"}'),
  definition('focus_terminal', '聚焦指定终端会话。', SELECTOR_PROPERTIES),
  definition('close_terminal', '关闭指定终端；可选择是否终止远程 tmux 任务。', `${SELECTOR_PROPERTIES},"terminate_remote":{"type":"boolean"}`),
  definition('reconnect_terminal', '重新连接指定 SSH/tmux 会话。', SELECTOR_PROPERTIES),
  definition('rename_terminal', '修改终端标签标题。', `${SELECTOR_PROPERTIES},"new_name":{"type":"string"},"title":{"type":"string"}`),
  definition('scroll_terminal', '将指定终端滚动到顶部或底部。', `${SELECTOR_PROPERTIES},"direction":{"type":"string"}`),
  definition('confirm_terminal', '批准或拒绝指定终端的待处理确认。', `${SELECTOR_PROPERTIES},"approve":{"type":"boolean"}`),
  definition('send_terminal_text', '向指定终端输入文本，可选择按回车。', `${SELECTOR_PROPERTIES},"text":{"type":"string"},"press_enter":{"type":"boolean"},"sync":{"type":"boolean"},"timeout_ms":{"type":"integer"}`),
  definition('send_terminal_keys', '向指定终端发送组合键。', `${SELECTOR_PROPERTIES},"keys":{"type":"array","items":{"type":"string"}}`),
  definition('read_terminal_screen', '读取指定终端当前屏幕和有限滚动历史。', `${SELECTOR_PROPERTIES},"lines":{"type":"integer"}`),
  definition('set_view_mode', '切换手机单视图或 Pad 平铺会话模式。', '"tiled":{"type":"boolean"}'),
  definition('set_auto_confirm', '配置自动确认开关和倒计时。', '"enabled":{"type":"boolean"},"delay_seconds":{"type":"integer"}'),
  definition('trigger_sync', '立即同步账号配置和操作记录。', '{}'),
  definition('get_ssh_public_key', '读取本机 SSH 公钥用于服务器授权。', '{}'),
  definition('add_workspace', '为指定主机添加一个工作区路径。', '"path":{"type":"string"},"name":{"type":"string"},"host_id":{"type":"string"},"host_name":{"type":"string"}'),
  definition('delete_workspace', '删除指定主机的本地工作区配置。', '"path":{"type":"string"},"host_id":{"type":"string"},"host_name":{"type":"string"}'),
  definition('chat_with_agent', '向当前或指定 Agent 会话发送对话内容。', `${SELECTOR_PROPERTIES},"text":{"type":"string"}`),
  definition('speak_to_user', '向用户返回一段简短的自然语言答复。', '"text":{"type":"string"}', '"text"'),
  definition('vibrate_phone', '请求设备短暂振动提醒。', '"duration_ms":{"type":"integer"}'),
  definition('get_device_state', '读取设备与应用可用状态。', '{}'),
  definition('navigate_screen', '导航到首页、终端、主机、Agent、日志或设置页。', '"screen":{"type":"string"}', '"screen"'),
  definition('close_awake', '结束本轮 Jarvis 聆听。', '"farewell":{"type":"string"}'),
  definition('get_task_status', '读取指定工作区的当前任务进度和末尾输出。', `${SELECTOR_PROPERTIES},"lines":{"type":"integer"}`),
  definition('manage_host', '列出、探测、新建、更新、删除、选择或排序主机配置。', `"action":{"type":"string"},"host_id":{"type":"string"},"name":{"type":"string"},"address":{"type":"string"},"port":{"type":"integer"},"username":{"type":"string"},"password":{"type":"string"},"lan_address":{"type":"string"},"external_address":{"type":"string"},"lan_port":{"type":"integer"},"external_port":{"type":"integer"},"icon":{"type":"string"},"to_index":{"type":"integer"}`),
  definition('manage_agent', '列出、新建、更新、删除或排序 Agent 预设。', `"action":{"type":"string"},"agent_id":{"type":"string"},"host_id":{"type":"string"},"name":{"type":"string"},"command":{"type":"string"},"icon":{"type":"string"},"to_index":{"type":"integer"}`),
  definition('manage_workspace', '列出、新建、更新、删除、排序本地工作区，或查询远端目录。', `"action":{"type":"string"},"host_id":{"type":"string"},"host_name":{"type":"string"},"workspace_id":{"type":"string"},"path":{"type":"string"},"old_path":{"type":"string"},"new_path":{"type":"string"},"name":{"type":"string"},"to_index":{"type":"integer"}`),
  definition('manage_remote_files', '列出远程文件、下载或交给系统分享面板。', `${SELECTOR_PROPERTIES},"action":{"type":"string"},"path":{"type":"string"},"remote_path":{"type":"string"}`),
  definition('send_wechat_message', '把待发送文本交给系统分享面板，最后由用户选择微信联系人并确认发送。', '"text":{"type":"string"},"friend_name":{"type":"string"}'),
  definition('manage_logs', '同步、查看操作历史，或从历史记录恢复会话。', '"action":{"type":"string"},"session_id":{"type":"string"},"limit":{"type":"integer"}'),
  definition('update_settings', '修改允许的布局、同步、Jarvis 和自动确认设置。', '"settings":{"type":"object"},"layout_mode":{"type":"string"},"auto_confirm":{"type":"boolean"},"auto_confirm_delay_seconds":{"type":"integer"},"jarvis_enabled":{"type":"boolean"}'),
  definition('manage_session_window', '聚焦或恢复会话；SSH 指纹仍需在系统确认框中由用户确认。', `${SELECTOR_PROPERTIES},"action":{"type":"string"}`),
  definition('start_watching_task', '开始监测指定任务，并在状态变化时通知用户。', SELECTOR_PROPERTIES),
  definition('stop_watching_task', '停止监测指定任务，未指定时停止全部。', SELECTOR_PROPERTIES),
  definition('get_watch_status', '读取当前后台任务监测状态。', SELECTOR_PROPERTIES),
  definition('manage_memory', '保存、检索、遗忘或统计 Jarvis 账户私有记忆。', '"action":{"type":"string"},"content":{"type":"string"},"query":{"type":"string"}'),
  definition('web_search', '检索外网资料并返回精简结果。', '"query":{"type":"string"},"limit":{"type":"integer"}', '"query"'),
  definition('web_fetch', '读取指定网页正文并按问题筛选相关段落。', '"url":{"type":"string"},"query":{"type":"string"}', '"url"')
];

/** Keeps the Android tool names and JSON-schema contract available to either model provider. */
export class JarvisToolRegistry {
  private readonly executor: JarvisToolExecutor;
  private readonly confirmation: JarvisToolConfirmation | undefined;

  constructor(executor: JarvisToolExecutor, confirmation?: JarvisToolConfirmation) {
    this.executor = executor;
    this.confirmation = confirmation;
  }

  listDefinitions(): McpToolDefinition[] {
    return DEFINITIONS.map((item: McpToolDefinition): McpToolDefinition => ({
      name: item.name, description: item.description, inputSchemaJson: item.inputSchemaJson
    }));
  }

  hasTool(name: string): boolean {
    return DEFINITIONS.some((item: McpToolDefinition): boolean => item.name === name);
  }

  buildModelManual(): string {
    return this.listDefinitions().map((item: McpToolDefinition): string =>
      `- ${item.name}: ${item.description}; schema=${item.inputSchemaJson}`).join('\n');
  }

  async executeTool(name: string, args: ToolArguments): Promise<ToolOpResult> {
    if (!this.hasTool(name)) return toolError(`未知的 Jarvis 工具：${name}`);
    if (requiresJarvisConfirmation(name, args)) {
      if (this.confirmation === undefined || !await this.confirmation.confirm(name, args)) {
        return toolError('用户取消了这项操作。');
      }
    }
    try {
      return await this.executor.execute(name, args);
    } catch (error) {
      return toolError(error instanceof Error ? error.message : String(error));
    }
  }
}

function toolError(detail: string): ToolOpResult {
  return { ok: false, detail, voiceSummary: detail, expectsFollowUp: false };
}
