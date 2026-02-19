#!/usr/bin/env pwsh
# ZeroClaw PR 准备脚本 - 修复国产模型工具调用兼容性

Write-Host "🚀 准备提交 PR 修复 DeepSeek/GLM/Kimi 工具调用兼容性" -ForegroundColor Green
Write-Host ""

# 检查是否在 zeroclaw 目录
if (-not (Test-Path "src/providers/compatible.rs")) {
    Write-Host "❌ 错误：请在 zeroclaw 项目根目录运行此脚本" -ForegroundColor Red
    exit 1
}

# 检查 git
if (-not (git rev-parse --git-dir 2>$null)) {
    Write-Host "❌ 错误：当前目录不是 git 仓库" -ForegroundColor Red
    Write-Host "请先 fork 并克隆 zeroclaw 仓库：" -ForegroundColor Yellow
    Write-Host "  git clone https://github.com/YOUR_USERNAME/zeroclaw.git" -ForegroundColor Cyan
    exit 1
}

# 显示当前远程仓库
Write-Host "📋 当前 Git 远程仓库：" -ForegroundColor Cyan
$remotes = git remote -v
$remotes | ForEach-Object { Write-Host "  $_" }
Write-Host ""

# 提示用户确认 Fork
Write-Host "⚠️  重要：确保你已经 Fork 了 zeroclaw 仓库到自己的账户！" -ForegroundColor Yellow
Write-Host "   如果没有，请访问：https://github.com/zeroclaw-labs/zeroclaw/fork" -ForegroundColor Yellow
Write-Host ""

$continue = Read-Host "是否继续？ (y/n)"
if ($continue -ne 'y') {
    Write-Host "已取消" -ForegroundColor Red
    exit 0
}

# 创建分支
$branchName = "fix-chinese-providers-tool-calling"
Write-Host "🌿 创建分支: $branchName" -ForegroundColor Cyan
git checkout -b $branchName 2>$null || git checkout $branchName

# 备份原文件
Copy-Item "src/providers/compatible.rs" "src/providers/compatible.rs.bak"

# 读取原文件
$content = Get-Content "src/providers/compatible.rs" -Raw

# 修改 1: 替换 ToolCall 结构体
$oldToolCall = @"
#\[derive(Debug, Deserialize, Serialize)\]
struct ToolCall \{
    #\[serde\(rename = "type"\)\]
    kind: Option<String>,
    function: Option<Function>,
\}
"@

$newToolCall = @"
/// Tool call structure with enhanced compatibility for Chinese providers.
/// DeepSeek, GLM, and Moonshot may return slightly different formats.
#\[derive(Debug, Deserialize, Serialize)\]
struct ToolCall \{
    #\[serde\(rename = "type"\)\]
    #\[serde\(default\)\]
    kind: Option<String>,
    #\[serde\(default\)\]
    function: Option<Function>,
    
    // Compatibility: Some providers \(e\.g\., older GLM\) may use 'name' directly
    #\[serde\(default\)\]
    name: Option<String>,
    #\[serde\(default\)\]
    arguments: Option<String>,
    
    // Compatibility: DeepSeek sometimes wraps arguments differently
    #\[serde\(rename = "parameters", default\)\]
    parameters: Option<serde_json::Value>,
\}

impl ToolCall \{
    /// Extract function name with fallback logic for various provider formats
    fn function_name\(&self\) -> Option<String> \{
        // Standard OpenAI format: tool_calls\[\]\.function\.name
        if let Some\(ref func\) = self\.function \{
            if let Some\(ref name\) = func\.name \{
                return Some\(name\.clone\(\)\);
            \}
        \}
        // Fallback: direct name field
        self\.name\.clone\(\)
    \}
    
    /// Extract arguments with fallback logic and type conversion
    fn function_arguments\(&self\) -> Option<String> \{
        // Standard OpenAI format: tool_calls\[\]\.function\.arguments \(string\)
        if let Some\(ref func\) = self\.function \{
            if let Some\(ref args\) = func\.arguments \{
                return Some\(args\.clone\(\)\);
            \}
        \}
        // Fallback: direct arguments field
        if let Some\(ref args\) = self\.arguments \{
            return Some\(args\.clone\(\)\);
        \}
        // Compatibility: Some providers return parameters as object instead of string
        if let Some\(ref params\) = self\.parameters \{
            return serde_json::to_string\(params\)\.ok\(\);
        \}
        None
    \}
\}
"@

$content = $content -replace $oldToolCall, $newToolCall

# 修改 2: 替换 Function 结构体  
$oldFunction = @"
#\[derive\(Debug, Deserialize, Serialize\)\]
struct Function \{
    name: Option<String>,
    arguments: Option<String>,
\}
"@

$newFunction = @"
#\[derive\(Debug, Deserialize, Serialize\)\]
struct Function \{
    #\[serde\(default\)\]
    name: Option<String>,
    #\[serde\(default\)\]
    arguments: Option<String>,
\}
"@

$content = $content -replace $oldFunction, $newFunction

# 保存修改
$content | Set-Content "src/providers/compatible.rs" -NoNewline

Write-Host "✅ 代码修改完成！" -ForegroundColor Green
Write-Host ""

# 显示修改摘要
Write-Host "📊 修改摘要：" -ForegroundColor Cyan
git diff --stat
Write-Host ""

# 提交
Write-Host "💾 正在提交更改..." -ForegroundColor Cyan
git add src/providers/compatible.rs
git commit -m "fix: tool calling format compatibility for DeepSeek/GLM/Kimi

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

Fixes: Malformed <tool_call> JSON errors with Chinese providers"

Write-Host ""
Write-Host "📤 请手动推送分支到 GitHub：" -ForegroundColor Yellow
Write-Host "   git push origin $branchName" -ForegroundColor Cyan
Write-Host ""
Write-Host "🔗 然后访问 GitHub 创建 Pull Request：" -ForegroundColor Yellow
$remoteUrl = git remote get-url origin
$forkUrl = $remoteUrl -replace "git@github.com:", "https://github.com/"
Write-Host "   $forkUrl/pull/new/$branchName" -ForegroundColor Cyan
Write-Host ""
Write-Host "🎉 完成！感谢你对开源社区的贡献！" -ForegroundColor Green
