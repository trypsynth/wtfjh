# wtfjh

What the fuck just happened?

You do something on your Mac, and wtfjh tells you what your Mac did about it, across every process, as a short plain-text timeline.

macOS logs thousands of lines a second, and nearly all of them have nothing to do with you. wtfjh listens to your Mac doing nothing first, then has you do the thing a few times. It throws out whatever happens anyway, and whatever didn't happen every time, doubts anything whose timing jumps around, and shows the most interesting part of what's left.

Here's some of what it says about opening Siri on macOS 27:

```
Siri opened. 91 processes did something unusual, mostly corespeechd, Siri AI, intelligenceflowd, assistant_cdmd, and privatecloudcomputed.

0 ms: Siri[69443] started
38 ms: Siri[1470]: application became active
46 ms: Siri[1470]: SiriNCActionHotkeyActivate - Unspecified
46 ms: Siri[69443] quit after 53 ms
145 ms: Siri[1470]: [Campo] Activation request handled successfully
229 ms: Siri AI: From SRUIFSiriSessionStateIdle; To SRUIFSiriSessionStateListening; Event SRUIFSiriSessionEventSpeechRecordingBegan
```

## Install

You need macOS 14 or later, and an administrator account, because macOS doesn't let other accounts read the log.

To download the latest release, for both Apple silicon and Intel:

```sh
curl -fLO https://github.com/trypsynth/wtfjh/releases/latest/download/wtfjh-macos.tar.gz
tar -xzf wtfjh-macos.tar.gz
sudo mkdir -p /usr/local/bin
sudo cp wtfjh-macos/wtfjh /usr/local/bin
```

It isn't notarized, so if you download it in a browser instead, macOS will probably refuse to open it.

To build it yourself, you also need Swift 6 or later:

```sh
git clone https://github.com/trypsynth/wtfjh
cd wtfjh
swift build -c release
sudo mkdir -p /usr/local/bin
sudo cp "$(swift build -c release --show-bin-path)/wtfjh" /usr/local/bin
```

## Use

To do something yourself, run it with nothing else, and follow along:

```sh
wtfjh
```

To have it run a command, put the command after `--`. It really does run it, three times unless you say otherwise:

```sh
wtfjh -- open -a Calculator
```

To look at something that already happened, give it the time. If it happened more than once, give it every time, and it'll only keep what they have in common:

```sh
wtfjh --at 06:31:04 --at 06:32:07
```

macOS doesn't keep its log for long. To hang on to a recording, save it, and look at it again whenever you like, with different options if you want:

```sh
wtfjh --save siri.json --at 06:31:04
wtfjh --load siri.json --all
```

Every app does a lot of the same things when it opens. To see only what's different about one, save a recording of something ordinary, and leave out whatever they have in common:

```sh
wtfjh --save fontbook.json -- open -a "Font Book"
wtfjh --unlike fontbook.json -- open -a Chess
```

wtfjh doesn't close what it opens, and opening an app that's already open isn't the same as launching it. To launch it fresh every time, have the command close it again: `wtfjh -- sh -c 'open -a Chess; sleep 2; pkill -x Chess'`.

A saved recording has everything that was logged at the time in it, not only what wtfjh shows. Only your account can read the file, but think before you send it to anybody.

`wtfjh --help` lists the rest of the options.

## Good to know

- Times count from the first event shown, and come from the first run.
- A number after a process's name, like `Siri[1470]`, is its process ID. You only get one when two processes have the same name, or when something starts or quits.
- Picking the interesting lines is guesswork. `--all` shows everything unusual, and `--about` nudges it toward the processes you care about. `--only` shows nothing but the ones you name.
- Opening one network connection can log hundreds of lines, so those are only counted. `--all` still lists them.
- When several processes say the same thing at once, they share a line.
- Long identifiers are cut down to `…`, because nobody wants to listen to those. `--raw` keeps them.
- macOS hides some of what it logs, and it shows up as `<private>`. wtfjh can't get it back.
- If you use VoiceOver, it logs what it's doing too. `--ignore VoiceOver` leaves it out.
- macOS throws away its quieter messages after a while, so `--at` works best on things that happened recently.
- The output can have file names, addresses, and other things about you in it. Read it before you post it.

## License

MIT. See [LICENSE](LICENSE).
