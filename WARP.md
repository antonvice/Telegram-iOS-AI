# WARP.md

This file provides guidance to WARP (warp.dev) when working with code in this repository.

## Development Environment Setup

### Prerequisites
- **Xcode 16.2** (specified in `versions.json`)
- **Python 3** for build system
- **macOS 15+** for building
- Ensure Xcode Command Line Tools are installed

### Project Setup
```bash
# Clone with submodules (critical for this project)
git clone --recursive -j8 https://github.com/Swiftgram/Telegram-iOS.git
cd Telegram-iOS

# Generate configuration (required for first build)
openssl rand -hex 8  # Generate random identifier for bundle
# Edit build-system/template_minimal_development_configuration.json with:
# - Your API credentials from https://my.telegram.org/apps
# - Team ID from Keychain Access certificate details
# - Bundle identifier using generated random string
```

## Common Commands

### Build System
This project uses a **Python-based Bazel wrapper** (`build-system/Make/Make.py`) rather than direct Bazel commands.

```bash
# Generate Xcode project (required before first build)
python3 build-system/Make/Make.py generateProject \
    --configurationPath=build-system/template_minimal_development_configuration.json \
    --xcodeManagedCodesigning

# Build the app
python3 build-system/Make/Make.py build \
    --configurationPath=your_configuration.json \
    --buildNumber=100001 \
    --configuration=debug_arm64

# Build for simulator
python3 build-system/Make/Make.py build \
    --configurationPath=your_configuration.json \
    --configuration=debug_sim_arm64

# Clean build cache
python3 build-system/Make/Make.py clean

# Run tests
python3 build-system/Make/Make.py test

# Query Bazel targets
python3 build-system/Make/Make.py query 'kind(ios_application, //...)'
```

### Configuration Options
- `debug_arm64` - Debug build for device
- `debug_sim_arm64` - Debug build for simulator  
- `release_arm64` - Release build for device
- `release_sim_arm64` - Release build for simulator

### Performance Options
```bash
# Use local cache directory for faster rebuilds
--cacheDir="$HOME/telegram-bazel-cache"

# Skip provisioning profiles for simulator-only builds
--disableProvisioningProfiles

# Override version checks (use cautiously)
--overrideXcodeVersion
```

## High-Level Architecture

### Main Application Structure
- **Main App**: `//Telegram:Telegram-iOS` - Primary iOS application target
- **Extensions**: Multiple app extensions for system integration:
  - `//Telegram/NotificationService:NotificationService` - Push notification processing
  - `//Telegram/NotificationContent:NotificationContent` - Rich notification display
  - `//Telegram/Share:Share` - Share extension
  - `//Telegram/SiriIntents:SiriIntents` - Siri integration
  - `//Telegram/WidgetKitWidget:Widget` - Home screen widgets
  - `//Telegram/Watch:Watch` - Apple Watch companion

### Core Modular Architecture
- **TelegramCore** (`submodules/TelegramCore/`) - Network layer, MTProto protocol, API client
- **Postbox** (`submodules/Postbox/`) - Local database and message storage system
- **TelegramUI** (`submodules/TelegramUI/`) - Main UI framework and chat interface
- **Display** (`submodules/Display/`) - Low-level UI components and AsyncDisplayKit integration
- **AccountContext** (`submodules/AccountContext/`) - User account and session management
- **SearchUI** (`submodules/SearchUI/`) - Search interface components

### Swiftgram Extensions
- **Swiftgram Modules** (`Swiftgram/`) - Fork-specific enhancements:
  - `SGConfig` - Configuration management
  - `SGSettingsUI` - Additional settings screens
  - `SGAPI` - Extended API functionality
  - `SGLogging` - Enhanced logging capabilities

## Key Directories

- **`submodules/`** - Core libraries organized as Bazel modules (270+ modules)
- **`Telegram/`** - Main app and extension targets with BUILD definitions
- **`Swiftgram/`** - Fork-specific modules and enhancements
- **`build-system/`** - Python-based build system and Bazel configuration
- **`third-party/`** - External dependencies (FFmpeg, WebRTC, crypto libraries)
- **`Tests/`** - Test targets (currently minimal per CLAUDE.md)

## Build System Essentials

### Key Configuration Files
- **`MODULE.bazel`** - Bazel module dependencies (rules_apple, rules_swift, external deps)
- **`.bazelrc`** - Build configurations and Apple platform settings  
- **`versions.json`** - Required tool versions (Xcode 16.2, Bazel 8.3.1, macOS 15)
- **`build-system/template_minimal_development_configuration.json`** - Development configuration template

### Build Targets Pattern
Most modules follow this pattern:
```
//submodules/ModuleName:ModuleName  # Swift library
//Telegram:Telegram-iOS            # Main application
//Telegram/Extension:Extension     # App extensions
```

## Development Workflow

### Code Quality Requirements
- **Comment-out removals**: When instructed to remove code, comment it out instead of deleting
- **Provide docstrings**: Document all functions with proper Swift documentation
- **Type annotations**: Use explicit type annotations in Swift code  
- **Security practices**: Sanitize inputs and handle sensitive data securely

### Workflow Rules
- **NEVER skip documentation consultation** - Always check existing docs
- **ALWAYS follow established workflow** - Respect the build system and module structure
- **Check existing implementations** - Search codebase before implementing new features
- **When adding libraries**: Refer to context7MCP for latest implementation patterns

### Code Style (per CLAUDE.md)
- **PascalCase** for types, **camelCase** for variables/methods
- Group and sort imports at top of files
- Proper error handling with sensitive data redaction
- Standard Swift/Objective-C formatting

## Search Implementation Analysis

### Current Search Architecture
The Telegram search system operates through several key components:

**Search UI Components**:
- `SearchBarNode` (`submodules/SearchBarNode/`) - Search input interface
- `ChatSearchNavigationContentNode` - Chat-specific search interface  
- `ChatListSearchContainerNode` - Global chat list search
- `WebSearchUI` - Web content search integration

**Search Data Flow**:
- **Local Search**: Uses `Postbox` database with message indexing
- **Global Search**: Server-assisted search via `TelegramCore` API calls
- **Specialized Search**: Hashtags (`HashtagSearchUI`), media, stickers, etc.

**Message Storage & Indexing**:
- Messages stored in `Postbox` (SQLite-based) with local indexing
- **NOT** all messages downloaded on init - fetched on-demand with local caching
- Search queries combine local indexed results with server queries
- Index includes message text, media metadata, and user/chat information

**Search Types**:
- **Message Search**: Text content within chats (`ChatHistorySearchContainerNode`)
- **Global Search**: Cross-chat and public content
- **Media Search**: Photos, videos, files, voice messages
- **Peer Search**: Users and chats

## Proposed: Semantic Search (Embeddings + Vector Index)

### Module Design
```
//submodules/SemanticSearch:SemanticSearch     # Core semantic search engine
//submodules/SemanticSearch:VectorIndex        # Vector storage and retrieval  
//submodules/SemanticSearch:EmbeddingEngine    # On-device embedding generation
```

### Implementation Strategy
**Embedding Generation**:
- Use Core ML for on-device text embedding (Apple Neural Engine optimization)
- Process messages, media captions, file names incrementally
- Background indexing with battery/thermal throttling

**Vector Storage**:
- Integrate sqlite-vec or similar statically-linked vector extension
- Store in Postbox alongside existing message data
- HNSW or IVF index for approximate nearest neighbor search

**Hybrid Search Architecture**:
- Combine semantic (vector) + lexical (current) search with rank fusion
- Feature flag controlled rollout
- Fallback to existing search for compatibility

**Privacy & Performance**:
- All processing on-device (no data leaves device)
- Incremental indexing for new messages
- Query-time embedding with caching

### Integration Points
- Hook into existing `SearchBarNode` interface
- Extend `Postbox` schema for vector storage
- Modify search result ranking in `ChatHistorySearchContainerNode`

## Proposed: TELEGRAM AI (On-device RAG)

### Module Architecture
```
//submodules/TelegramAI:Core            # RAG engine and context management
//submodules/TelegramAI:UI              # AI interface components
//submodules/TelegramAI:Integration     # Chat integration hooks
```

### RAG Pipeline Design
**Components**:
1. **Retriever**: Query semantic search index for relevant message context
2. **Context Builder**: Assemble conversation threads with token budgeting
3. **Generator**: Apple Foundation Models via Core ML/Apple Intelligence APIs
4. **Safety Layer**: Content filtering and response validation

**Integration Strategy**:
- New AI chat interface (separate from regular chat)
- Context from message history via semantic search
- Respect existing privacy settings and message encryption
- Opt-in feature with granular controls

**Technical Constraints**:
- Core ML model size limits for App Store distribution
- On-device inference latency considerations  
- Memory usage during long conversations
- Apple Intelligence API availability and limits

### UI Integration
- New tab or chat mode for AI interactions
- Message context indicators showing source messages
- Settings for AI behavior and privacy controls
- Respect existing UI patterns from `TelegramUI` modules

Both proposed features maintain strict on-device processing to align with Telegram's privacy principles while leveraging Apple's ML frameworks for performance.