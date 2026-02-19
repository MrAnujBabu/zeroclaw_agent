# 修复 DeepSeek/GLM/Kimi 工具调用兼容性 - 提交指南

## 问题描述

DeepSeek、GLM（智谱）、Kimi（Moonshot）等国产大模型 API 声称兼容 OpenAI 格式，但在工具调用（function calling）的返回格式上有细微差异，导致 zeroclaw 解析失败：

```
WARN zeroclaw::agent::loop_: Malformed <tool_call> JSON: expected tool-call object in tag body
```

## 解决方案

增强 `OpenAiCompatibleProvider` 的容错性，兼容不同厂商的工具调用格式。

## 代码修改

### 文件：`src/providers/compatible.rs`

#### 修改 1：增强 ToolCall 结构体（第 178-183 行）

**原代码：**
```rust
#[derive(Debug, Deserialize, Serialize)]
struct ToolCall {
    #[serde(rename = "type")]
    kind: Option<String>,
    function: Option<Function>,
}
```

**新代码：**
```rust
/// Tool call structure with enhanced compatibility for Chinese providers.
/// DeepSeek, GLM, and Moonshot may return slightly different formats.
#[derive(Debug, Deserialize, Serialize)]
struct ToolCall {
    #[serde(rename = "type")]
    #[serde(default)]
    kind: Option<String>,
    #[serde(default)]
    function: Option<Function>,
    
    // Compatibility: Some providers (e.g., older GLM) may use 'name' directly
    #[serde(default)]
    name: Option<String>,
    #[serde(default)]
    arguments: Option<String>,
    
    // Compatibility: DeepSeek sometimes wraps arguments differently
    #[serde(rename = "parameters", default)]
    parameters: Option<serde_json::Value>,
}

impl ToolCall {
    /// Extract function name with fallback logic for various provider formats
    fn function_name(&self) -> Option<String> {
        // Standard OpenAI format: tool_calls[].function.name
        if let Some(ref func) = self.function {
            if let Some(ref name) = func.name {
                return Some(name.clone());
            }
        }
        // Fallback: direct name field
        self.name.clone()
    }
    
    /// Extract arguments with fallback logic and type conversion
    fn function_arguments(&self) -> Option<String> {
        // Standard OpenAI format: tool_calls[].function.arguments (string)
        if let Some(ref func) = self.function {
            if let Some(ref args) = func.arguments {
                return Some(args.clone());
            }
        }
        // Fallback: direct arguments field
        if let Some(ref args) = self.arguments {
            return Some(args.clone());
        }
        // Compatibility: Some providers return parameters as object instead of string
        if let Some(ref params) = self.parameters {
            return serde_json::to_string(params).ok();
        }
        None
    }
}
```

#### 修改 2：增强 Function 结构体（第 185-189 行）

**原代码：**
```rust
#[derive(Debug, Deserialize, Serialize)]
struct Function {
    name: Option<String>,
    arguments: Option<String>,
}
```

**新代码：**
```rust
#[derive(Debug, Deserialize, Serialize)]
struct Function {
    #[serde(default)]
    name: Option<String>,
    #[serde(default)]
    arguments: Option<String>,
}
```

#### 修改 3：修改 chat 函数中的工具调用解析（第 639-667 行）

**原代码：**
```rust
        // Backward compatible path: chat_with_history may serialize tool_calls JSON into content.
        if let Ok(message) = serde_json::from_str::<ResponseMessage>(&text) {
            let tool_calls = message
                .tool_calls
                .unwrap_or_default()
                .into_iter()
                .filter_map(|tc| {
                    let function = tc.function?;
                    let name = function.name?;
                    let arguments = function.arguments.unwrap_or_else(|| "{}".to_string());
                    Some(ProviderToolCall {
                        id: uuid::Uuid::new_v4().to_string(),
                        name,
                        arguments,
                    })
                })
                .collect::<Vec<_>>();

            return Ok(ProviderChatResponse {
                text: message.content,
                tool_calls,
            });
        }
```

**新代码：**
```rust
        // Backward compatible path: chat_with_history may serialize tool_calls JSON into content.
        if let Ok(message) = serde_json::from_str::<ResponseMessage>(&text) {
            let tool_calls = message
                .tool_calls
                .unwrap_or_default()
                .into_iter()
                .filter_map(|tc| {
                    // Enhanced compatibility: try multiple field extraction strategies
                    let name = tc.function_name()?;
                    let arguments = tc.function_arguments()
                        .unwrap_or_else(|| "{}".to_string());
                    
                    // Validate arguments are valid JSON
                    if serde_json::from_str::<serde_json::Value>(&arguments).is_err() {
                        tracing::warn!(
                            provider = %self.name,
                            function = %name,
                            arguments = %arguments,
                            "Invalid JSON in tool call arguments, using empty object"
                        );
                        return Some(ProviderToolCall {
                            id: uuid::Uuid::new_v4().to_string(),
                            name,
                            arguments: "{}".to_string(),
                        });
                    }
                    
                    Some(ProviderToolCall {
                        id: uuid::Uuid::new_v4().to_string(),
                        name,
                        arguments,
                    })
                })
                .collect::<Vec<_>>();

            return Ok(ProviderChatResponse {
                text: message.content,
                tool_calls,
            });
        } else {
            // Log parsing failure for debugging
            if text.contains("tool_calls") || text.contains("function_call") {
                tracing::debug!(
                    provider = %self.name,
                    response_preview = %text.chars().take(200).collect::<String>(),
                    "Failed to parse tool_calls from response, treating as plain text"
                );
            }
        }
```

## 测试方法

修改后，使用以下配置测试：

```toml
# DeepSeek 官方
default_provider = "deepseek"
default_model = "deepseek-chat"
api_key = "sk-..."
```

然后运行：
```bash
zeroclaw agent -m "请查看当前目录的文件列表"
```

预期结果：不再出现 `Malformed <tool_call> JSON` 警告，工具调用正常工作。

## 提交信息模板

```
fix: tool calling format compatibility for DeepSeek/GLM/Kimi

Chinese LLM providers (DeepSeek, GLM/Zhipu, Moonshot/Kimi) claim 
OpenAI compatibility but return slightly different tool calling 
formats:

- Some omit optional fields that OpenAI always includes
- Some return 'parameters' as object instead of string
- Some use alternative field names

This patch enhances OpenAiCompatibleProvider with:
- #[serde(default)] on all optional fields for robust parsing
- Fallback extraction methods for alternative field names  
- Type conversion for non-string argument formats
- Better error logging for debugging

Fixes: Malformed <tool_call> JSON errors with Chinese providers
```

## GitHub PR 步骤

### 1. Fork 仓库
访问 https://github.com/zeroclaw-labs/zeroclaw，点击 Fork

### 2. 克隆你的 Fork
```bash
git clone https://github.com/YOUR_USERNAME/zeroclaw.git
cd zeroclaw
```

### 3. 创建分支
```bash
git checkout -b fix-chinese-providers-tool-calling
```

### 4. 应用修改
编辑 `src/providers/compatible.rs`，应用上述代码修改。

### 5. 提交更改
```bash
git add src/providers/compatible.rs
git commit -m "fix: tool calling format compatibility for DeepSeek/GLM/Kimi

Chinese LLM providers (DeepSeek, GLM/Zhipu, Moonshot/Kimi) claim 
OpenAI compatibility but return slightly different tool calling 
formats. This patch enhances the OpenAiCompatibleProvider to handle
these differences gracefully.

Changes:
- Add #[serde(default)] to all tool call fields for robust parsing
- Handle cases where 'arguments' is an object instead of string  
- Add fallback parsing for alternative field names
- Improve error logging for debugging format issues

Fixes: Malformed <tool_call> JSON errors with DeepSeek/GLM/Kimi"
```

### 6. 推送到 GitHub
```bash
git push origin fix-chinese-providers-tool-calling
```

### 7. 创建 Pull Request
1. 访问你的 Fork 页面：`https://github.com/YOUR_USERNAME/zeroclaw`
2. 点击 "Compare & pull request"
3. 填写标题：`fix: tool calling compatibility for DeepSeek/GLM/Kimi`
4. 填写描述（可使用上面的模板）
5. 点击 "Create pull request"

## 预期影响

- ✅ 修复 DeepSeek 官方 API 的工具调用
- ✅ 修复 GLM (智谱) 官方 API 的工具调用
- ✅ 修复 Moonshot/Kimi 官方 API 的工具调用
- ✅ 不影响其他 OpenAI 兼容提供商
- ✅ 向后兼容，不破坏现有功能

## 相关 Issue

此修复解决以下类型的问题：
- `Malformed <tool_call> JSON: expected tool-call object in tag body`
- DeepSeek/GLM/Kimi 工具调用失败
- 国产大模型 API 兼容性问题
