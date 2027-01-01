"""Which person said which words in Freestyle: the second listen.

bin/fm_freestyle.py owns the conversation and asks Deepgram; this file only
works things out, without threads, network or files. docs/freestyle.md is the
owner's guide.

Deepgram's live speaker labels come at once but need some twenty seconds of
each person, and often never split two people who sound alike. Its labels for
recorded sound split them from the first short sentences on, a few seconds
later. So the words show at once under the live label, and shortly after the
same sound is heard once more as a recording:

  known samples of each voice + the words not settled yet -> Recording -> Deepgram
  its speaker for each moment -> who_is_who -> the voice of each stretch of words

A word is a dict the conversation keeps: text, start and end (its place, in
seconds of this conversation's sound), voice, live (connection and live
speaker), sure, votes (the listens so far, by voice, None for somebody who has
no voice yet) and agreed (how many of the last in a row said the voice it has,
0 before the first). `sure` is
LIKELY for "This is Alex", which ties words to a name but may also be said
about somebody else, and CERTAIN for "My name is Alex" or a line a person
moved, which no second listen changes.

Sound is only ever held in memory: the last KEEP_SECONDS, and up to
SAMPLE_SECONDS of each voice, until the conversation ends.
"""

from __future__ import annotations

import dataclasses
import re
from typing import Any, Dict, Iterable, List, Optional, Set, Tuple

Word = Dict[str, Any]
Heard = Tuple[float, float, int]  # start, end and speaker of one word

LIKELY, CERTAIN = 1, 2
KEEP_SECONDS = 150
SAMPLE_SECONDS = 6
KNOWN_SECONDS = 4  # of a voice's own sound, after which it is known well enough to settle what it said
SAMPLE_MIN_SECONDS = 0.8
NEW_VOICE_SECONDS = 0.5
BREATH_SECONDS = 0.3  # a gap after which somebody else may be speaking
EDGE_SECONDS = 0.2
CLIP_GAP_SECONDS = 1.0  # a longer quiet is left out of a recording

NAME = r"(?P<name>[A-Z][\w'’-]{1,30})"
HELLO = r"(?:[Hh](?:i|ello|ey)[.,!]?\s+)"
OPENS = HELLO + r"*(?:[Aa]nd,?\s+)?" + HELLO + "*"  # said by whoever gives the name after it
ENDS = r"(?=\s*(?:[.,!?]|$|speaking\b|here\b|" + OPENS + r"(?:[Tt]his is|[Mm]y name(?: is|['’]s))\b))"
INTRODUCED_RE = re.compile(r"(?:^|[.!?]\s+|\b(?=" + HELLO + r"))(?P<me>" + OPENS + r"[Tt]his is )" + NAME + ENDS
                           + r"|\b(?P<my>" + OPENS + r"[Mm]y name(?: is|['’]s) )" + NAME.replace("name", "own"))
# Straight after one introduction the next needs no new sentence: "This is Alex, this is Sam."
AND_RE = re.compile(r"[\s.,!?]*(?P<me>" + OPENS + r"[Tt]his is )" + NAME + ENDS)


def introductions(words: List[Word]) -> List[Tuple[int, int, str, int]]:
    """(first word, word after the last, name, LIKELY or CERTAIN) for everyone who is named in <words>."""
    text, starts = "", []
    for word in words:
        starts.append(len(text))
        text += word["text"] + " "
    text = text.rstrip()
    found, at = [], 0
    while True:
        said = (AND_RE.match(text, at) if found else None) or INTRODUCED_RE.search(text, at)
        if said is None:
            return found
        groups = said.groupdict()
        mine = groups.get("my") is not None
        first, name, at = said.start("my" if mine else "me"), groups["own" if mine else "name"], said.end()
        inside = [i for i, start in enumerate(starts) if first <= start < at]
        if inside:
            found.append((inside[0], inside[-1] + 1, name.rstrip("'’-"), CERTAIN if mine else LIKELY))


def spoken_seconds(words: Iterable[Word]) -> float:
    return sum(max(0.0, word["end"] - word["start"]) for word in words)


def stretches(words: List[Word]) -> List[List[Word]]:
    """<words> cut where the speaker may have changed: after a sentence or a breath."""
    cut: List[List[Word]] = []
    for word in words:
        last = cut[-1][-1] if cut else None
        if last is None or last["text"][-1:] in ".!?" or word["start"] - last["end"] >= BREATH_SECONDS \
                or last["line"] != word["line"]:
            cut.append([])
        cut[-1].append(word)
    return cut


class Sound:
    """The last KEEP_SECONDS of the conversation, in memory. Places are seconds since its start."""

    def __init__(self, rate: int) -> None:
        self.rate, self.held, self.gone = rate, bytearray(), 0

    def add(self, pcm: bytes) -> float:
        """Takes the next samples; returns the place where they end."""
        self.held += pcm
        extra = len(self.held) - (KEEP_SECONDS + 10) * self.rate * 2
        if extra > 10 * self.rate * 2:
            del self.held[:extra]
            self.gone += extra
        return (self.gone + len(self.held)) / (self.rate * 2)

    def cut(self, start: float, end: float) -> bytes:
        """The sound between two places; empty when its beginning is no longer held."""
        first, last = (int(max(0.0, place) * self.rate) * 2 - self.gone for place in (start, end))
        return bytes(self.held[first:last]) if 0 <= first < last else b""


@dataclasses.dataclass(frozen=True)
class Sample:
    start: float
    end: float
    sure: int
    pcm: bytes


class Samples:
    """A few seconds of each voice, to know it by later."""

    def __init__(self, sound: Sound) -> None:
        self.sound, self.of = sound, {}  # type: Sound, Dict[int, List[Sample]]

    def learn(self, voice: int, said: List[Word]) -> None:
        start, end = said[0]["start"], min(said[-1]["end"], said[0]["start"] + SAMPLE_SECONDS)
        pcm = self.sound.cut(start, end)
        if end - start < SAMPLE_MIN_SECONDS or not pcm:
            return
        mine = [known for known in self.of.get(voice, []) if known.end <= start or known.start >= end]
        mine.append(Sample(start, end, max(word["sure"] for word in said), pcm))
        mine.sort(key=lambda known: (-known.sure, known.start - known.end))
        kept: List[Sample] = []
        for known in mine:
            if sum(one.end - one.start for one in kept) < SAMPLE_SECONDS:
                kept.append(known)
        self.of[voice] = kept

    def unlearn(self, start: float, end: float) -> None:
        """These words were somebody else's."""
        for voice, mine in self.of.items():
            self.of[voice] = [known for known in mine if known.end <= start or known.start >= end]

    def seconds(self, voice: int) -> float:
        return sum(known.end - known.start for known in self.of.get(voice, []))


class Recording:
    """One sound made of the known samples and the words to be judged, and what was heard in it."""

    def __init__(self, sound: Sound, samples: Samples, words: List[Word]) -> None:
        self.words, self.pcm = words, bytearray()
        # Where each part lies in the recording, and the place or the voice it stands for.
        self.parts: List[Tuple[float, float, Optional[float], int]] = []
        rate = sound.rate * 2
        gap = bytes(int(0.5 * sound.rate) * 2)

        def add(pcm: bytes, place: Optional[float], voice: int) -> None:
            if pcm:
                start = len(self.pcm) / rate
                self.pcm += pcm
                self.parts.append((start, len(self.pcm) / rate, place, voice))
                self.pcm.extend(gap)

        for voice, mine in samples.of.items():
            for known in mine:
                add(known.pcm, None, voice)
        clips: List[List[float]] = []
        for word in words:
            start, end = max(0.0, word["start"] - EDGE_SECONDS), word["end"] + EDGE_SECONDS
            if clips and start - clips[-1][1] < CLIP_GAP_SECONDS:
                clips[-1][1] = max(end, clips[-1][1])
            else:
                clips.append([start, end])
        for start, end in clips:
            add(sound.cut(start, end), start, 0)

    def heard(self, answer: List[Heard]) -> Tuple[Dict[int, Dict[int, float]], List[Heard]]:
        """What Deepgram heard in the recording, as seconds of each speaker in
        each known voice's samples, and as places in the conversation."""
        known: Dict[int, Dict[int, float]] = {}
        places = []
        for start, end, speaker in answer:
            part = next((part for part in self.parts if part[0] <= (start + end) / 2 < part[1]), None)
            if part is None:
                continue
            if part[2] is None:
                by = known.setdefault(part[3], {})
                by[speaker] = by.get(speaker, 0.0) + end - start
            else:
                places.append((start - part[0] + part[2], end - part[0] + part[2], speaker))
        return known, places


def who_is_who(known: Dict[int, Dict[int, float]], guessed: Dict[int, Dict[int, float]],
               spoken: Dict[int, float], before: Dict[int, Dict[int, float]],
               labels: Dict[int, Set[Any]]) -> Tuple[Dict[int, Optional[int]], Dict[int, List[int]]]:
    """Matches a recording's speakers to voices.

    <known> and <guessed> hold, for each voice, its seconds under each speaker:
    in sound known to be that voice's, and in words that only carry its live
    label. <spoken> is each speaker's seconds among the words, and <before>
    holds, for each voice named in them, each speaker's seconds before that in
    words of other voices. <labels> are the live labels of each voice's words.
    Returns the voice of each speaker (None: somebody new; left out: it cannot be
    told), and for a speaker who may be any of several known voices, all of
    those, since this recording does not tell them apart."""
    claims: Dict[int, List[int]] = {}
    for voice, by in known.items():
        if by:
            claims.setdefault(max(by, key=lambda speaker: by[speaker]), []).append(voice)
    owner: Dict[int, Optional[int]] = {}
    free = []
    for speaker, voices in claims.items():
        voices.sort(key=lambda voice: -known[voice][speaker])
        owner[speaker] = voices[0]
        free += voices[1:]
    loose = []
    for speaker in sorted(spoken, key=lambda speaker: -spoken[speaker]):
        if speaker in owner:
            continue
        # A known voice's own sound partly under a second speaker: one person heard as two.
        voice = max(known, key=lambda voice: known[voice].get(speaker, 0.0), default=None)
        if voice is not None and known[voice].get(speaker, 0.0) >= 1.0:
            owner[speaker] = voice
        elif spoken[speaker] >= NEW_VOICE_SECONDS:
            loose.append(speaker)
    unsure: List[int] = []
    if len(free) == 1:
        # Two voices lie under one speaker, and one of them may be who talks under a loose one: the one whose live
        # label those words have, if the two have labels of their own, or else the one of whom far less is known.
        shared, pair = next((speaker, voices) for speaker, voices in claims.items() if len(voices) > 1)
        told = {}
        if all(labels.get(voice) for voice in pair) and not labels[pair[0]] & labels[pair[1]]:
            for speaker in loose:
                first, second = (guessed.get(voice, {}).get(speaker, 0.0) for voice in pair)
                if first != second:
                    told[speaker] = pair[0] if first > second else pair[1]
        less = pair[1] if known[pair[0]][shared] >= 2 * known[pair[1]][shared] else None
        for speaker in sorted(loose, key=lambda speaker: speaker not in told):
            fits = [voice for voice in pair if sum(known[voice].values()) < KNOWN_SECONDS
                    and before.get(voice, {}).get(speaker, 0.0) < NEW_VOICE_SECONDS]
            voice = told.get(speaker, less)
            if voice in fits:
                owner[speaker], owner[shared] = voice, pair[0] if voice == pair[1] else pair[1]
                free, unsure = [], []
                break
            if voice is None and fits:
                unsure.append(speaker)
        loose = [speaker for speaker in loose if speaker not in owner and speaker not in unsure]
    pairs = sorted(((seconds, voice, speaker) for voice, by in guessed.items() if not known.get(voice)
                    for speaker, seconds in by.items() if speaker in loose), reverse=True)
    for _, voice, speaker in pairs:
        if speaker not in owner and voice not in owner.values():
            owner[speaker] = voice
    for speaker in loose:
        owner.setdefault(speaker, None)
    alike = {speaker: voices for speaker, voices in
             ((speaker, [voice for voice in voices if voice == owner[speaker] or voice in free]) for speaker, voices in claims.items())
             if len(voices) > 1}
    alike.update((speaker, pair) for speaker in unsure)
    return owner, alike


def judge(recording: Recording, answer: List[Heard], voices: Iterable[int]) -> Tuple[List[Tuple[List[Word], int]], Dict[int, Optional[int]], Dict[int, List[int]]]:
    """What a second listen found: each stretch of words with its speaker, then
    who_is_who's two answers. <voices> are those still there."""
    known, places = recording.heard(answer)
    known = {voice: by for voice, by in known.items() if voice in voices}
    guessed: Dict[int, Dict[int, float]] = {}
    spoken: Dict[int, float] = {}
    found, heard = [], []
    for said in stretches(recording.words):
        under: Dict[int, float] = {}
        for word in said:
            for start, end, speaker in places:
                both = min(end, word["end"]) - max(start, word["start"])
                if both > 0:
                    under[speaker] = under.get(speaker, 0.0) + both
                    heard.append((word, speaker, both))
                    by = (known if word["sure"] else guessed).setdefault(word["voice"], {})
                    by[speaker] = by.get(speaker, 0.0) + both
        if under:
            speaker = max(under, key=lambda speaker: under[speaker])
            spoken[speaker] = spoken.get(speaker, 0.0) + spoken_seconds(said)
            found.append((said, speaker))
    before: Dict[int, Dict[int, float]] = {}
    labels: Dict[int, Set[Any]] = {}
    for word in recording.words:
        labels.setdefault(word["voice"], set()).add(word["live"])
        if word["sure"] and word["voice"] not in before:
            by = before[word["voice"]] = {}
            for other, speaker, seconds in heard:
                if other["start"] < word["start"] and other["voice"] != word["voice"]:
                    by[speaker] = by.get(speaker, 0.0) + seconds
    owner, alike = who_is_who(known, guessed, spoken, before, labels)
    return found, owner, alike
