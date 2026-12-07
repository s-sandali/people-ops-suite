// Copyright (c) 2026 WSO2 LLC. (https://www.wso2.com).
//
// WSO2 LLC. licenses this file to you under the Apache License,
// Version 2.0 (the "License"); you may not use this file except
// in compliance with the License.
// You may obtain a copy of the License at
//
// http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing,
// software distributed under the License is distributed on an
// "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
// KIND, either express or implied.  See the License for the
// specific language governing permissions and limitations
// under the License.
import meet_app.database;
import meet_app.driveservice;

import ballerina/log;

# Whether a value is a Salesforce record id: 15 case-sensitive characters, or 18 with the
# case-insensitive suffix. Checked before the id reaches a query or another service's URL.
#
# + id - The value to check
# + return - true for a well-formed id
isolated function isSalesforceId(string id) returns boolean =>
    re `[a-zA-Z0-9]{15}([a-zA-Z0-9]{3})?`.isFullMatch(id);

# The 18-character form of a Salesforce id. meet-app stores the 18-character ids the add-on
# reads from Salesforce, so a 15-character id given by hand would otherwise match nothing.
# The three extra characters encode, for each block of five, which characters are upper case.
#
# + id - A well-formed id (see isSalesforceId)
# + return - The 18-character id
isolated function toEighteenCharId(string id) returns string {
    if id.length() != 15 {
        return id;
    }
    string suffixAlphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ012345";
    string suffix = "";
    foreach int block in 0 ..< 3 {
        int flags = 0;
        foreach int i in 0 ..< 5 {
            string c = id.substring(block * 5 + i, block * 5 + i + 1);
            if c >= "A" && c <= "Z" {
                flags += 1 << i;
            }
        }
        suffix += suffixAlphabet.substring(flags, flags + 1);
    }
    return id + suffix;
}

# Every Drive file a meeting has: the recording, transcript and smart notes ids on the meeting
# row (pre-V6, still read), and every part's file. Each id appears once: the V6 migration gave
# each row's existing file a part too.
#
# + candidate - The meeting, as the account purge read it
# + return - The Drive file ids, or error if the parts could not be read
isolated function accountMeetingFileIds(database:AccountPurgeCandidate candidate) returns string[]|error {
    string[] fileIds = [];
    foreach string? fileId in [candidate.recordingFileId, candidate.transcriptFileId, candidate.smartNotesFileId] {
        addFileId(fileIds, fileId);
    }
    database:PartKind[] kinds = [database:RECORDING_PART, database:TRANSCRIPT_PART, database:SMART_NOTE_PART];
    foreach database:PartKind kind in kinds {
        database:MeetingPart[] parts = check database:getMeetingParts(kind, candidate.meetingId);
        foreach database:MeetingPart part in parts {
            addFileId(fileIds, part.driveFileId);
        }
    }
    return fileIds;
}

isolated function addFileId(string[] fileIds, string? fileId) {
    if fileId is string && fileId.trim() != "" && fileIds.indexOf(fileId) == () {
        fileIds.push(fileId);
    }
}

# Deletes a meeting's Drive files. A file Drive no longer has counts as deleted, so a purge
# that failed part-way can simply run again.
#
# + meetingId - The meeting, for the log
# + fileIds - Its Drive file ids
# + return - [files Drive no longer had, whether every file is now gone]
isolated function deleteMeetingFiles(int meetingId, string[] fileIds) returns [int, boolean] {
    int alreadyGone = 0;
    boolean allDeleted = true;
    foreach string fileId in fileIds {
        boolean|error deleted = driveservice:deleteFile(fileId);
        if deleted is error {
            log:printError(string `Account purge: could not delete Drive file ${fileId} of meeting ${meetingId}.`,
                    deleted);
            allDeleted = false;
            continue;
        }
        if !deleted {
            alreadyGone += 1;
        }
    }
    return [alreadyGone, allDeleted];
}
