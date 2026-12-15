Aurora68 LisaTCP test floppy - TCP/IP for the Apple Lisa over a serial line (SLIP)
==================================================================================
15 December 2026. Test release: please report what works and what does not.

What is on the floppy
---------------------
Aurora68-LisaTCP.dc42 is a 400K Lisa diskette (DiskCopy 4.2 image, with tags),
volume "Aurora68 LisaTCP". It holds two Lisa Office System tools:

  Aurora68 Network   a small network window: ping, telnet, and the settings
                     for the serial line. It carries the TCP/IP stack itself
                     (Riptide, about 218 KB), which goes along when the tool
                     is copied.
  Aurora68 Clock     an analogue clock and calendar. "Set the Time from the
                     Network" in its menu asks an internet time server (NTP)
                     and sets the Lisa's clock.

Both run on an unmodified Lisa 2 (68000) with the Lisa Office System 3.x.
The TCP/IP stack runs on the Lisa's own 68000; the Lisa talks to a Linux
computer over its Serial B port with SLIP, and Linux passes the traffic on.

What you need
-------------
- A Lisa 2/5, 2/10 or Macintosh XL with Lisa Office System 3.0 or 3.1 on a
  hard disk (ProFile or Widget), 1 MB of RAM or more (tested with 2 MB), and
  a working 400K diskette drive.
- A Linux computer with a serial port (a USB-to-RS-232 adapter is fine).
- A null-modem cable from the Lisa's Serial B (DB-25) to the PC (see below).

1. Writing the floppy
---------------------
The image is a standard 400K Lisa disk image in DiskCopy 4.2 format,
including the 12-byte tags the Lisa file system needs. Use any one of:

- Floppy Emu (BMOW) in Lisa mode: copy Aurora68-LisaTCP.dc42 to its SD card
  and pick it from the menu. No real diskette needed.
- Disk Copy 4.2 on a 68000 Macintosh with an 800K drive: open the image and
  "Make a Copy" onto a 400K (single-sided) or 800K disk. Disk Copy writes the
  tags.
- Applesauce, or any other flux tool that writes Lisa/Mac 400K GCR disks WITH
  tags. A tool that writes only the 512-byte sectors and drops the tags will
  produce a disk the Lisa cannot read.

2. Installing on the Lisa
-------------------------
1. Start the Lisa Office System as usual.
2. Insert the diskette. Its icon appears at the bottom of the desktop;
   open it.
3. Drag "Aurora68 Network" onto your hard disk's icon, then "Aurora68 Clock".
   (The network stack file is copied along with Aurora68 Network.)
4. Put the diskette away (select it, File/Print > Put Away).
The two tools are now in the hard disk's window. You can also try them
straight from the diskette, but run them from the hard disk if you can.

3. The cable
------------
The Lisa's Serial B port is a DB-25 connector on the back panel. The stack
uses no hardware handshaking, so three wires are enough. Lisa DB-25 to a PC
DB-9 (the usual USB adapter end):

    Lisa DB-25          PC DB-9
    pin 2  (TxD)  --->  pin 2  (RxD)
    pin 3  (RxD)  <---  pin 3  (TxD)
    pin 7  (GND)  ----  pin 5  (GND)

A ready-made "DB-9 female to DB-25 male null-modem cable" does this; check the
connector genders against your Lisa and adapter. If you have a straight
(modem) cable, add a null-modem adapter.

If nothing at all comes back later, some adapters want their own handshake
lines satisfied: on the PC end, link pins 7 and 8 (RTS-CTS) and pins 1, 4
and 6 (DCD-DTR-DSR).

4. Linux setup
--------------
Replace /dev/ttyUSB0 with your serial port and eth0 with the interface that
reaches the internet (see "ip route" for the default route). These addresses
are only examples on a private range: 10.68.76.1 is the Linux end, 10.68.76.2
the Lisa.

    sudo slattach -p slip -s 19200 /dev/ttyUSB0 &
    sudo ip addr add 10.68.76.1 peer 10.68.76.2 dev sl0
    sudo ip link set sl0 mtu 1006 up

The Lisa sends packets of up to 1006 bytes (the SLIP standard's size); Linux
starts sl0 at 296, so the mtu step matters.

Check it: "ip addr show sl0" lists 10.68.76.1 peer 10.68.76.2.

To let the Lisa reach the internet (needed for the Clock's network time and
for names like pool.ntp.org), have Linux route and translate for it:

    sudo sysctl -w net.ipv4.ip_forward=1
    sudo iptables -t nat -A POSTROUTING -s 10.68.76.2 -o eth0 -j MASQUERADE

(With nftables instead of iptables, add the equivalent masquerade rule.)

The Lisa also needs a name server. Use the one your network already uses
(often your router's address, see /etc/resolv.conf or "resolvectl status"),
or a public one such as 1.1.1.1 or 8.8.8.8.

To stop: kill the slattach process (the sl0 interface goes away with it).

5. Setting up the Lisa side
---------------------------
1. In Preferences, make sure nothing (no printer or modem) is set up on
   Serial B; the network needs the port to itself.
2. Open Aurora68 Network. Type, then press Return:

       serial b 19200 10.68.76.2 10.68.76.1 NAMESERVER

   (Serial port, baud rate, the Lisa's address, the Linux end's address, and
   the name server's address, which may be left out.) The baud rate is one of 300, 600, 1200, 2400,
   4800, 9600 or 19200 and must match slattach's -s. The settings are kept
   on the hard disk (a file named LisaTCP.slip) and used every time
   from then on. "serial" alone shows them; "serial off" turns SLIP off.
3. Try it:

       ping 10.68.76.1 3            three echoes to the Linux end
       ping 1.1.1.1 3               the internet, if routing is set up
       telnet HOST PORT             a line-by-line telnet session;
                                    Apple-period (Apple key and .) ends it

   A quick thing to telnet to: on the Linux computer, run
   "nc -l -p 2323" (or "nc -l 2323") and then on the Lisa
   "telnet 10.68.76.1 2323". What you type on either side appears on the
   other.
4. Close Aurora68 Network, open Aurora68 Clock, and choose "Set the Time from
   the Network" from its menu. The status line says where the time came from.
   The Clock asks pool.ntp.org first (through the name server and the
   internet); if that fails it asks the Linux end itself. So without internet
   routing, an NTP server on the Linux computer does the job, e.g. chrony
   with these two lines added to /etc/chrony/chrony.conf (then restart it):

       allow 10.68.76.2
       local stratum 10

Known limits
------------
- 19200 baud is the fastest rate offered. Expect ping times around 150 ms on
  a stock 68000 at 19200.
- Only one tool can use the network at a time ("another tool has the
  network").
- An unmodified Lisa OS keeps years only within Apple's range (up to 1995),
  so the Clock sets the day and time from the network but the year cannot be
  stored as today's.
- IPv4 only over SLIP.

How it was tested
-----------------
In the Aurora68 Lisa emulator, set up as a stock Lisa 2/5 (68000, 2 MB,
single-sided 400K drive) running the Lisa Office System 3.0: the diskette was
inserted, both tools dragged to the ProFile, and over SLIP at 19200 baud to a
Linux SLIP peer the Network tool pinged (3 of 3 answered), held a telnet
session, and the Clock set the time from an NTP server. It has NOT yet been
tried on a real Lisa: that is what this floppy is for.

What to report
--------------
Your Lisa model, RAM, OS version, how you wrote the disk, your cable and
adapter, and what each step above showed (a photo of the screen helps).
Please leave out your own network addresses, passwords and the like.

Licences
--------
The TCP/IP stack is Riptide (GPL-2.0-only), source at
https://github.com/farsonic/riptide (branch lisa-port). The two tools are
part of Aurora68. They were built with Apple's Lisa Workshop, so they include
parts of Apple's Lisa Pascal run-time libraries.
