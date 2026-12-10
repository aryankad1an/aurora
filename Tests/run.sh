#!/bin/zsh
# Runs every Swift test program. Stops at the first failure.
set -eo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT

# run <test name> <swiftc arguments…>: builds a test with the app files it needs.
run() {
  local name=$1; shift
  echo "== $name"
  swiftc "$@" Tests/${name}.swift -o "$out/$name"
  "$out/$name"
}

run BounceParsingTests Aurora/Models/BounceParsing.swift
run RecipientNameTests Aurora/Models/RecipientName.swift Aurora/Models/MailTemplate.swift 
run MailboxNamesTests Aurora/Models/MailboxNames.swift Aurora/Models/RecipientName.swift 
run MailQueueTests -parse-as-library -default-isolation MainActor Aurora/Models/MailQueue.swift Aurora/Models/MailBatch.swift Aurora/Models/MailTemplate.swift Aurora/Models/GmailAuthError.swift Aurora/Support/JSONFile.swift
run ReplyCheckpointTests -parse-as-library Aurora/Models/ReplyCheckpoint.swift Aurora/Models/ReplyCheckLog.swift Aurora/Models/GmailAuthError.swift Aurora/Support/JSONFile.swift 
run GmailReadPolicyTests -parse-as-library Aurora/Models/GmailReadPolicy.swift 
run ReplyCheckCoverageTests -parse-as-library Aurora/Models/ReplyCheckpoint.swift 
run AlsoKnownAsTests -parse-as-library -default-isolation MainActor Aurora/Models/Job.swift Aurora/Models/FresherHiring.swift Aurora/Models/RecipientName.swift Aurora/Models/Search.swift Aurora/Models/KeyRing.swift Aurora/Models/Sealing.swift Aurora/Support/Keychain.swift 
run SearchTests -parse-as-library -default-isolation MainActor Aurora/Models/Job.swift Aurora/Models/FresherHiring.swift Aurora/Models/RecipientName.swift Aurora/Models/Search.swift Aurora/Models/KeyRing.swift Aurora/Models/Sealing.swift Aurora/Support/Keychain.swift 
run WidgetSnapshotTests -parse-as-library Shared/WidgetSnapshot.swift
run SealingTests -parse-as-library Aurora/Models/Sealing.swift Aurora/Models/KeyRing.swift 
run PersonalisedLineTests -parse-as-library -default-isolation MainActor Aurora/Models/PersonalisedLineStore.swift Aurora/Models/RecipientName.swift Aurora/Models/MailTemplate.swift Aurora/Support/JSONFile.swift 
run PromptIdeasTests -parse-as-library Aurora/Models/PromptIdeas.swift Aurora/Models/RecipientName.swift Aurora/Models/MailTemplate.swift
run RoleTitleTests -parse-as-library Aurora/Models/RoleTitle.swift
run TextDiffTests -parse-as-library Aurora/Models/TextDiff.swift
run WritingActionTests -parse-as-library Aurora/Models/WritingAction.swift Aurora/Models/TextDiff.swift 
run DatabaseSessionTests -parse-as-library -default-isolation MainActor Aurora/Models/DatabaseSession.swift

for name in ReplySyncTests EndToEndSyncTests PaginationAndLazyLoadTests CompanyAndUndoTests MutationVerifier; do
  echo "== $name"
  swift Tests/${name}.swift
done
echo "All tests passed."
