#!/usr/bin/env python3
"""KAISA demo-only account provisioner. Requires Python 3; no third-party packages.
Run locally on a trusted machine. Never upload the service_role key or credentials CSV.
No real identity verification is performed; canonical Tier 2 entitlements are DEMO fixtures.
Existing records are not overwritten unless the account was provisioned by this exact script.
"""
import csv
import getpass
import json
import os
import sys
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, urlopen
from urllib.error import HTTPError

URL = "https://otcqubquogwdedycaval.supabase.co"
MARKER = "kaisa_cso_demo_v1"
DATA = [
  {
    "ref": "R01",
    "name": "Rafael M. Dalis",
    "first": "Rafael",
    "last": "Dalis",
    "middle": "M.",
    "email": "angel.lustre2005+rafael.m.dalis.r01@gmail.com",
    "birthday": "1981-02-02",
    "mobile": "00000000001",
    "street": "Unit 1, Sample Street",
    "org": "Veterans Federation of the Philippines Cavite City Post"
  },
  {
    "ref": "R02",
    "name": "Arnold A. Mendoza",
    "first": "Arnold",
    "last": "Mendoza",
    "middle": "A.",
    "email": "angel.lustre2005+arnold.a.mendoza.r02@gmail.com",
    "birthday": "1982-03-03",
    "mobile": "00000000002",
    "street": "Unit 2, Sample Street",
    "org": "Samahan Mandaragat ng Brgy. 14"
  },
  {
    "ref": "R03",
    "name": "Jesus M. Morallos",
    "first": "Jesus",
    "last": "Morallos",
    "middle": "M.",
    "email": "angel.lustre2005+jesus.m.morallos.r03@gmail.com",
    "birthday": "1983-04-04",
    "mobile": "00000000003",
    "street": "Unit 3, Sample Street",
    "org": "Samahang Mangingisda ng Brgy. 30"
  },
  {
    "ref": "R04",
    "name": "Demetrio Hilario, Jr.",
    "first": "Demetrio",
    "last": "Hilario",
    "middle": "",
    "email": "angel.lustre2005+demetrio.hilario.r04@gmail.com",
    "birthday": "1984-05-05",
    "mobile": "00000000004",
    "street": "Unit 4, Sample Street",
    "org": "Samahan ng Mangingisda ng Brgy. 29M"
  },
  {
    "ref": "R05",
    "name": "Edgardo Ramirez",
    "first": "Edgardo",
    "last": "Ramirez",
    "middle": "",
    "email": "angel.lustre2005+edgardo.ramirez.r05@gmail.com",
    "birthday": "1985-06-06",
    "mobile": "00000000005",
    "street": "Unit 5, Sample Street",
    "org": "Cavite National High School Retirees Club"
  },
  {
    "ref": "R06",
    "name": "Suzeneth S. Maldonado",
    "first": "Suzeneth",
    "last": "Maldonado",
    "middle": "S.",
    "email": "angel.lustre2005+suzeneth.s.maldonado.r06@gmail.com",
    "birthday": "1986-07-07",
    "mobile": "00000000006",
    "street": "Unit 6, Sample Street",
    "org": "Parents of Persons with Disability Association"
  },
  {
    "ref": "R07",
    "name": "Arnel Viray",
    "first": "Arnel",
    "last": "Viray",
    "middle": "",
    "email": "angel.lustre2005+arnel.viray.r07@gmail.com",
    "birthday": "1987-08-08",
    "mobile": "00000000007",
    "street": "Unit 7, Sample Street",
    "org": "Samahang Mangingisda ng Brgy. 36M"
  },
  {
    "ref": "R08",
    "name": "Ronalyn Villamor",
    "first": "Ronalyn",
    "last": "Villamor",
    "middle": "",
    "email": "angel.lustre2005+ronalyn.villamor.r08@gmail.com",
    "birthday": "1988-09-09",
    "mobile": "00000000008",
    "street": "Unit 8, Sample Street",
    "org": "Solo Parents of Barangay 24"
  },
  {
    "ref": "R09",
    "name": "Reginald A. Ordoñez",
    "first": "Reginald",
    "last": "Ordoñez",
    "middle": "A.",
    "email": "angel.lustre2005+reginald.a.ordonez.r09@gmail.com",
    "birthday": "1989-10-10",
    "mobile": "00000000009",
    "street": "Unit 9, Sample Street",
    "org": "Alyansang Mangingisda ng Kabite para sa Pagbabago (ALMAKAPA) ng Brgy. 58A"
  },
  {
    "ref": "R10",
    "name": "Christian Montefalcon",
    "first": "Christian",
    "last": "Montefalcon",
    "middle": "",
    "email": "angel.lustre2005+christian.montefalcon.r10@gmail.com",
    "birthday": "1990-11-11",
    "mobile": "00000000010",
    "street": "Unit 10, Sample Street",
    "org": "(SAMBA 58M) ALMAKAPA Org."
  },
  {
    "ref": "R11",
    "name": "Joel P. Timuat",
    "first": "Joel",
    "last": "Timuat",
    "middle": "P.",
    "email": "angel.lustre2005+joel.p.timuat.r11@gmail.com",
    "birthday": "1991-12-12",
    "mobile": "00000000011",
    "street": "Unit 11, Sample Street",
    "org": "Tau Gamma Phi Cavite City Council"
  },
  {
    "ref": "R12",
    "name": "Rodelio G. Benitez",
    "first": "Rodelio",
    "last": "Benitez",
    "middle": "G.",
    "email": "angel.lustre2005+rodelio.g.benitez.r12@gmail.com",
    "birthday": "1992-01-13",
    "mobile": "00000000012",
    "street": "Unit 12, Sample Street",
    "org": "Samahang Mangingisda ng Brgy. 10B"
  },
  {
    "ref": "R13",
    "name": "Mars M. Magbitang",
    "first": "Mars",
    "last": "Magbitang",
    "middle": "M.",
    "email": "angel.lustre2005+mars.m.magbitang.r13@gmail.com",
    "birthday": "1993-02-14",
    "mobile": "00000000013",
    "street": "Unit 13, Sample Street",
    "org": "Cavite City Vikings Riders Club"
  },
  {
    "ref": "R14",
    "name": "Richard A. Gabriel",
    "first": "Richard",
    "last": "Gabriel",
    "middle": "A.",
    "email": "angel.lustre2005+richard.a.gabriel.r14@gmail.com",
    "birthday": "1994-03-15",
    "mobile": "00000000014",
    "street": "Unit 14, Sample Street",
    "org": "Cavite City Unlad Leaders"
  },
  {
    "ref": "R15",
    "name": "Jad Emmanuel Bonus",
    "first": "Jad",
    "last": "Bonus",
    "middle": "Emmanuel",
    "email": "angel.lustre2005+jad.emmanuel.bonus.r15@gmail.com",
    "birthday": "1995-04-16",
    "mobile": "00000000015",
    "street": "Unit 15, Sample Street",
    "org": "Kabataang Kabitenyo"
  },
  {
    "ref": "R16",
    "name": "Rodel Baisamo",
    "first": "Rodel",
    "last": "Baisamo",
    "middle": "",
    "email": "angel.lustre2005+rodel.baisamo.r16@gmail.com",
    "birthday": "1996-05-17",
    "mobile": "00000000016",
    "street": "Unit 16, Sample Street",
    "org": "Water Village Association of Brgy. 61M"
  },
  {
    "ref": "R17",
    "name": "Aquilino P. Signo",
    "first": "Aquilino",
    "last": "Signo",
    "middle": "P.",
    "email": "angel.lustre2005+aquilino.p.signo.r17@gmail.com",
    "birthday": "1997-06-18",
    "mobile": "00000000017",
    "street": "Unit 17, Sample Street",
    "org": "Samahang Mandaragat ng Bry. 10A"
  },
  {
    "ref": "R18",
    "name": "Ruben Rivera",
    "first": "Ruben",
    "last": "Rivera",
    "middle": "",
    "email": "angel.lustre2005+ruben.rivera.r18@gmail.com",
    "birthday": "1998-07-19",
    "mobile": "00000000018",
    "street": "Unit 18, Sample Street",
    "org": "Samahan ng Mangingisda ng Brgy. 29A"
  },
  {
    "ref": "R19",
    "name": "Erlinda Ferrer",
    "first": "Erlinda",
    "last": "Ferrer",
    "middle": "",
    "email": "angel.lustre2005+erlinda.ferrer.r19@gmail.com",
    "birthday": "1999-08-20",
    "mobile": "00000000019",
    "street": "Unit 19, Sample Street",
    "org": "Samahang Mandaragat ng Brgy. 13"
  },
  {
    "ref": "R20",
    "name": "Rey Dela Cruz",
    "first": "Rey",
    "last": "Cruz",
    "middle": "Dela",
    "email": "angel.lustre2005+rey.dela.cruz.r20@gmail.com",
    "birthday": "1980-09-21",
    "mobile": "00000000020",
    "street": "Unit 20, Sample Street",
    "org": "Samahan ng Nagkakaisang Anak ng Bagong Pook (SNAB)"
  },
  {
    "ref": "R21",
    "name": "Pstra. Mercedita G. Sanding",
    "first": "Mercedita",
    "last": "Sanding",
    "middle": "G.",
    "email": "angel.lustre2005+mercedita.g.sanding.r21@gmail.com",
    "birthday": "1981-10-22",
    "mobile": "00000000021",
    "street": "Unit 21, Sample Street",
    "org": "Community of Anti Drug Abuse Coalition of Cavite City"
  },
  {
    "ref": "R22",
    "name": "Abelardo Solomon",
    "first": "Abelardo",
    "last": "Solomon",
    "middle": "",
    "email": "angel.lustre2005+abelardo.solomon.r22@gmail.com",
    "birthday": "1982-11-23",
    "mobile": "00000000022",
    "street": "Unit 22, Sample Street",
    "org": "Bayani Ka"
  },
  {
    "ref": "R23",
    "name": "Michael I. Santiago",
    "first": "Michael",
    "last": "Santiago",
    "middle": "I.",
    "email": "angel.lustre2005+michael.i.santiago.r23@gmail.com",
    "birthday": "1983-12-24",
    "mobile": "00000000023",
    "street": "Unit 23, Sample Street",
    "org": "Mutya Riders Club (MRC)"
  },
  {
    "ref": "R24",
    "name": "Leideriza G. Pangilinan",
    "first": "Leideriza",
    "last": "Pangilinan",
    "middle": "G.",
    "email": "angel.lustre2005+leideriza.g.pangilinan.r24@gmail.com",
    "birthday": "1984-01-25",
    "mobile": "00000000024",
    "street": "Unit 24, Sample Street",
    "org": "DC Green Dragon"
  },
  {
    "ref": "R25",
    "name": "Elmar T. Carranza",
    "first": "Elmar",
    "last": "Carranza",
    "middle": "T.",
    "email": "angel.lustre2005+elmar.t.carranza.r25@gmail.com",
    "birthday": "1985-02-26",
    "mobile": "00000000025",
    "street": "Unit 25, Sample Street",
    "org": "Samahan Laman Dagat"
  },
  {
    "ref": "R26",
    "name": "Rolando Ronquillo",
    "first": "Rolando",
    "last": "Ronquillo",
    "middle": "",
    "email": "angel.lustre2005+rolando.ronquillo.r26@gmail.com",
    "birthday": "1986-03-27",
    "mobile": "00000000026",
    "street": "Unit 26, Sample Street",
    "org": "Samahan ng Mandaragat ng Brgy. 11"
  },
  {
    "ref": "R27",
    "name": "Sheryl Sincosa",
    "first": "Sheryl",
    "last": "Sincosa",
    "middle": "",
    "email": "angel.lustre2005+sheryl.sincosa.r27@gmail.com",
    "birthday": "1987-04-01",
    "mobile": "00000000027",
    "street": "Unit 27, Sample Street",
    "org": "Cavite City Angels"
  },
  {
    "ref": "R28",
    "name": "Dennis Malihan",
    "first": "Dennis",
    "last": "Malihan",
    "middle": "",
    "email": "angel.lustre2005+dennis.malihan.r28@gmail.com",
    "birthday": "1988-05-02",
    "mobile": "00000000028",
    "street": "Unit 28, Sample Street",
    "org": "Barangay 42 A Fishermen Association"
  },
  {
    "ref": "R29",
    "name": "Rebecca A. Negos",
    "first": "Rebecca",
    "last": "Negos",
    "middle": "A.",
    "email": "angel.lustre2005+rebecca.a.negos.r29@gmail.com",
    "birthday": "1989-06-03",
    "mobile": "00000000029",
    "street": "Unit 29, Sample Street",
    "org": "Ciudad de Cavite Charities, Inc."
  },
  {
    "ref": "R30",
    "name": "Luzviminda L. Aguilar",
    "first": "Luzviminda",
    "last": "Aguilar",
    "middle": "L.",
    "email": "angel.lustre2005+luzviminda.l.aguilar.r30@gmail.com",
    "birthday": "1990-07-04",
    "mobile": "00000000030",
    "street": "Unit 30, Sample Street",
    "org": "Child Development Workers"
  },
  {
    "ref": "R31",
    "name": "Lilibeth S. Martinez",
    "first": "Lilibeth",
    "last": "Martinez",
    "middle": "S.",
    "email": "angel.lustre2005+lilibeth.s.martinez.r31@gmail.com",
    "birthday": "1991-08-05",
    "mobile": "00000000031",
    "street": "Unit 31, Sample Street",
    "org": "CNHS Class of 1976"
  },
  {
    "ref": "R32",
    "name": "Gemmalyn N. Marcelino",
    "first": "Gemmalyn",
    "last": "Marcelino",
    "middle": "N.",
    "email": "angel.lustre2005+gemmalyn.n.marcelino.r32@gmail.com",
    "birthday": "1992-09-06",
    "mobile": "00000000032",
    "street": "Unit 32, Sample Street",
    "org": "Ciudad de Oro"
  },
  {
    "ref": "R33",
    "name": "Luciano H. Saquilayan",
    "first": "Luciano",
    "last": "Saquilayan",
    "middle": "H.",
    "email": "angel.lustre2005+luciano.h.saquilayan.r33@gmail.com",
    "birthday": "1993-10-07",
    "mobile": "00000000033",
    "street": "Unit 33, Sample Street",
    "org": "Samahan ng Mangingisda ng Brgy. 5"
  },
  {
    "ref": "R34",
    "name": "Romeo D. Geslani",
    "first": "Romeo",
    "last": "Geslani",
    "middle": "D.",
    "email": "angel.lustre2005+romeo.d.geslani.r34@gmail.com",
    "birthday": "1994-11-08",
    "mobile": "00000000034",
    "street": "Unit 34, Sample Street",
    "org": "The Golden Hearts Club"
  },
  {
    "ref": "R35",
    "name": "Rizaldy Razon",
    "first": "Rizaldy",
    "last": "Razon",
    "middle": "",
    "email": "angel.lustre2005+rizaldy.razon.r35@gmail.com",
    "birthday": "1995-12-09",
    "mobile": "00000000035",
    "street": "Unit 35, Sample Street",
    "org": "Samahan ng Mangingisda ng Cavite (SAMACA)"
  },
  {
    "ref": "R36",
    "name": "Ruel Romualdo Samoy",
    "first": "Ruel",
    "last": "Samoy",
    "middle": "Romualdo",
    "email": "angel.lustre2005+ruel.romualdo.samoy.r36@gmail.com",
    "birthday": "1996-01-10",
    "mobile": "00000000036",
    "street": "Unit 36, Sample Street",
    "org": "Quadra Kamarites"
  },
  {
    "ref": "R37",
    "name": "Alma A. Rivera",
    "first": "Alma",
    "last": "Rivera",
    "middle": "A.",
    "email": "angel.lustre2005+alma.a.rivera.r37@gmail.com",
    "birthday": "1997-02-11",
    "mobile": "00000000037",
    "street": "Unit 37, Sample Street",
    "org": "Fish Vendor Association of Brgy. 49M (FAB 49M)"
  },
  {
    "ref": "R38",
    "name": "Arnel Viray",
    "first": "Arnel",
    "last": "Viray",
    "middle": "",
    "email": "angel.lustre2005+arnel.viray.r38@gmail.com",
    "birthday": "1998-03-12",
    "mobile": "00000000038",
    "street": "Unit 38, Sample Street",
    "org": "Alyansang Mangingisda ng Cavite para sa Pagbabago ALMA-KAPA"
  },
  {
    "ref": "R39",
    "name": "Rona Villocino",
    "first": "Rona",
    "last": "Villocino",
    "middle": "",
    "email": "angel.lustre2005+rona.villocino.r39@gmail.com",
    "birthday": "1999-04-13",
    "mobile": "00000000039",
    "street": "Unit 39, Sample Street",
    "org": "School Parent Teacher Association (Estansuela Elementary School)"
  },
  {
    "ref": "R40",
    "name": "Louie Parnala",
    "first": "Louie",
    "last": "Parnala",
    "middle": "",
    "email": "angel.lustre2005+louie.parnala.r40@gmail.com",
    "birthday": "1980-05-14",
    "mobile": "00000000040",
    "street": "Unit 40, Sample Street",
    "org": "Youth for Righteousness and Responsibility (Y4RR)"
  },
  {
    "ref": "R41",
    "name": "Jamilla Dr. Bausing",
    "first": "Jamilla",
    "last": "Bausing",
    "middle": "Dr.",
    "email": "angel.lustre2005+jamilla.dr.bausing.r41@gmail.com",
    "birthday": "1981-06-15",
    "mobile": "00000000041",
    "street": "Unit 41, Sample Street",
    "org": "JJC (Junior Jaycees) Cavite City"
  },
  {
    "ref": "R42",
    "name": "Ronaldo Molina",
    "first": "Ronaldo",
    "last": "Molina",
    "middle": "",
    "email": "angel.lustre2005+ronaldo.molina.r42@gmail.com",
    "birthday": "1982-07-16",
    "mobile": "00000000042",
    "street": "Unit 42, Sample Street",
    "org": "Samahan ng Mandaragat-Tindera at Operator"
  },
  {
    "ref": "R43",
    "name": "Jennalyn Caranza",
    "first": "Jennalyn",
    "last": "Caranza",
    "middle": "",
    "email": "angel.lustre2005+jennalyn.caranza.r43@gmail.com",
    "birthday": "1983-08-17",
    "mobile": "00000000043",
    "street": "Unit 43, Sample Street",
    "org": "OFW Community of Cavite City"
  },
  {
    "ref": "R44",
    "name": "Randy Dela Cruz",
    "first": "Randy",
    "last": "Cruz",
    "middle": "Dela",
    "email": "angel.lustre2005+randy.dela.cruz.r44@gmail.com",
    "birthday": "1984-09-18",
    "mobile": "00000000044",
    "street": "Unit 44, Sample Street",
    "org": "Buhay Tangway"
  },
  {
    "ref": "R45",
    "name": "Placeholder President R45",
    "first": "Placeholder",
    "last": "R45",
    "middle": "President",
    "email": "angel.lustre2005+placeholder.president.r45.r45@gmail.com",
    "birthday": "1985-10-19",
    "mobile": "00000000045",
    "street": "Unit 45, Sample Street",
    "org": "Barkadahang '96"
  },
  {
    "ref": "R46",
    "name": "Placeholder President R46",
    "first": "Placeholder",
    "last": "R46",
    "middle": "President",
    "email": "angel.lustre2005+placeholder.president.r46.r46@gmail.com",
    "birthday": "1986-11-20",
    "mobile": "00000000046",
    "street": "Unit 46, Sample Street",
    "org": "LDES Helping Hands"
  },
  {
    "ref": "R47",
    "name": "Annabelle Concepcion",
    "first": "Annabelle",
    "last": "Concepcion",
    "middle": "",
    "email": "angel.lustre2005+annabelle.concepcion.r47@gmail.com",
    "birthday": "1987-12-21",
    "mobile": "00000000047",
    "street": "Unit 47, Sample Street",
    "org": "Team Lescav"
  },
  {
    "ref": "R48",
    "name": "Placeholder President R48",
    "first": "Placeholder",
    "last": "R48",
    "middle": "President",
    "email": "angel.lustre2005+placeholder.president.r48.r48@gmail.com",
    "birthday": "1988-01-22",
    "mobile": "00000000048",
    "street": "Unit 48, Sample Street",
    "org": "Unlad Cavite Builders Association"
  },
  {
    "ref": "R49",
    "name": "Ferdinand Espiritu",
    "first": "Ferdinand",
    "last": "Espiritu",
    "middle": "",
    "email": "angel.lustre2005+ferdinand.espiritu.r49@gmail.com",
    "birthday": "1989-02-23",
    "mobile": "00000000049",
    "street": "Unit 49, Sample Street",
    "org": "Samahang Mangingisda ng Bagong Pook 48M (SMBP48M)"
  },
  {
    "ref": "R50",
    "name": "Gian Carlo Gabuco",
    "first": "Gian",
    "last": "Gabuco",
    "middle": "Carlo",
    "email": "angel.lustre2005+gian.carlo.gabuco.r50@gmail.com",
    "birthday": "1990-03-24",
    "mobile": "00000000050",
    "street": "Unit 50, Sample Street",
    "org": "Teatro Caviteño"
  },
  {
    "ref": "R51",
    "name": "Virgita F. Leyco",
    "first": "Virgita",
    "last": "Leyco",
    "middle": "F.",
    "email": "angel.lustre2005+virgita.f.leyco.r51@gmail.com",
    "birthday": "1991-04-25",
    "mobile": "00000000051",
    "street": "Unit 51, Sample Street",
    "org": "Association of Senior Citizens of Brgy. 62M – Kangkong"
  },
  {
    "ref": "R52",
    "name": "Mario M. Gayagaya",
    "first": "Mario",
    "last": "Gayagaya",
    "middle": "M.",
    "email": "angel.lustre2005+mario.m.gayagaya.r52@gmail.com",
    "birthday": "1992-05-26",
    "mobile": "00000000052",
    "street": "Unit 52, Sample Street",
    "org": "Naic, Cavite, Tanza, Rosario, Noveleta Transport Cooperative (NACATRONO)"
  },
  {
    "ref": "R53",
    "name": "Wilbery Dacoscos",
    "first": "Wilbery",
    "last": "Dacoscos",
    "middle": "",
    "email": "angel.lustre2005+wilbery.dacoscos.r53@gmail.com",
    "birthday": "1993-06-27",
    "mobile": "00000000053",
    "street": "Unit 53, Sample Street",
    "org": "Tropang Samahang Inuuna ang Komunidad Lagi (SIAKOL)"
  },
  {
    "ref": "R54",
    "name": "Angeline Maranan",
    "first": "Angeline",
    "last": "Maranan",
    "middle": "",
    "email": "angel.lustre2005+angeline.maranan.r54@gmail.com",
    "birthday": "1994-07-01",
    "mobile": "00000000054",
    "street": "Unit 54, Sample Street",
    "org": "Holistic for All"
  },
  {
    "ref": "R55",
    "name": "Christopher Paredes",
    "first": "Christopher",
    "last": "Paredes",
    "middle": "",
    "email": "angel.lustre2005+christopher.paredes.r55@gmail.com",
    "birthday": "1995-08-02",
    "mobile": "00000000055",
    "street": "Unit 55, Sample Street",
    "org": "Cavite Monitoring Group Inc"
  },
  {
    "ref": "R56",
    "name": "Agnes Bermoy",
    "first": "Agnes",
    "last": "Bermoy",
    "middle": "",
    "email": "angel.lustre2005+agnes.bermoy.r56@gmail.com",
    "birthday": "1996-09-03",
    "mobile": "00000000056",
    "street": "Unit 56, Sample Street",
    "org": "Mother's Hope Group of Cavite City"
  },
  {
    "ref": "R57",
    "name": "Don Christopher G. Noble",
    "first": "Don",
    "last": "Noble",
    "middle": "Christopher G.",
    "email": "angel.lustre2005+don.christopher.g.noble.r57@gmail.com",
    "birthday": "1997-10-04",
    "mobile": "00000000057",
    "street": "Unit 57, Sample Street",
    "org": "The Caviteñan"
  },
  {
    "ref": "A01",
    "name": "Bishop Emer Jason R. Grepo, PhD",
    "first": "Emer",
    "last": "Grepo",
    "middle": "Jason R.",
    "email": "angel.lustre2005+emer.jason.r.grepo.a01@gmail.com",
    "birthday": "1998-11-05",
    "mobile": "00000000058",
    "street": "Unit 58, Sample Street",
    "org": "Pearl of the Orient International Auxiliary Chaplains Values Educators Inc."
  },
  {
    "ref": "A02",
    "name": "John Samuel De Guzman",
    "first": "John",
    "last": "Guzman",
    "middle": "Samuel De",
    "email": "angel.lustre2005+john.samuel.de.guzman.a02@gmail.com",
    "birthday": "1999-12-06",
    "mobile": "00000000059",
    "street": "Unit 59, Sample Street",
    "org": "2T22 Children's Rescue Organization Inc."
  },
  {
    "ref": "A03",
    "name": "Rev. Jecer E. Azares",
    "first": "Jecer",
    "last": "Azares",
    "middle": "E.",
    "email": "angel.lustre2005+jecer.e.azares.a03@gmail.com",
    "birthday": "1980-01-07",
    "mobile": "00000000060",
    "street": "Unit 60, Sample Street",
    "org": "Victory Church of Jesus Christ the Light of the World Philippines Inc."
  },
  {
    "ref": "A04",
    "name": "Bishop Rufino F. De Guzman",
    "first": "Rufino",
    "last": "Guzman",
    "middle": "F. De",
    "email": "angel.lustre2005+rufino.f.de.guzman.a04@gmail.com",
    "birthday": "1981-02-08",
    "mobile": "00000000061",
    "street": "Unit 61, Sample Street",
    "org": "Kadakilaan Christian Church Inc."
  },
  {
    "ref": "A05",
    "name": "Anthony B. Castro",
    "first": "Anthony",
    "last": "Castro",
    "middle": "B.",
    "email": "angel.lustre2005+anthony.b.castro.a05@gmail.com",
    "birthday": "1982-03-09",
    "mobile": "00000000062",
    "street": "Unit 62, Sample Street",
    "org": "Unlad Cavite Riders Club Matatag Inc."
  },
  {
    "ref": "A06",
    "name": "Cornelio B. Madrigal",
    "first": "Cornelio",
    "last": "Madrigal",
    "middle": "B.",
    "email": "angel.lustre2005+cornelio.b.madrigal.a06@gmail.com",
    "birthday": "1983-04-10",
    "mobile": "00000000063",
    "street": "Unit 63, Sample Street",
    "org": "Samahan Mandaragat ng Cañacao Bay (SAMACABA)"
  },
  {
    "ref": "A07",
    "name": "Demetrio G. Salomon",
    "first": "Demetrio",
    "last": "Salomon",
    "middle": "G.",
    "email": "angel.lustre2005+demetrio.g.salomon.a07@gmail.com",
    "birthday": "1984-05-11",
    "mobile": "00000000064",
    "street": "Unit 64, Sample Street",
    "org": "CC2N Ministries, Inc."
  },
  {
    "ref": "A08",
    "name": "Ptra. Mercedita G. Sanding",
    "first": "Ptra.",
    "last": "Sanding",
    "middle": "Mercedita G.",
    "email": "angel.lustre2005+ptra.mercedita.g.sanding.a08@gmail.com",
    "birthday": "1985-06-12",
    "mobile": "00000000065",
    "street": "Unit 65, Sample Street",
    "org": "Mt. Zion Gospel Church Inc."
  },
  {
    "ref": "A09",
    "name": "Mariano B. Duua, Jr.",
    "first": "Mariano",
    "last": "Duua",
    "middle": "B.",
    "email": "angel.lustre2005+mariano.b.duua.a09@gmail.com",
    "birthday": "1986-07-13",
    "mobile": "00000000066",
    "street": "Unit 66, Sample Street",
    "org": "Pesohos Association Inc."
  },
  {
    "ref": "A10",
    "name": "Maricel Rodil",
    "first": "Maricel",
    "last": "Rodil",
    "middle": "",
    "email": "angel.lustre2005+maricel.rodil.a10@gmail.com",
    "birthday": "1987-08-14",
    "mobile": "00000000067",
    "street": "Unit 67, Sample Street",
    "org": "Federation of Kalipunan ng Liping Pilipina (KALIPI) ng Brgy. 7"
  },
  {
    "ref": "A11",
    "name": "Rovellia Dullera",
    "first": "Rovellia",
    "last": "Dullera",
    "middle": "",
    "email": "angel.lustre2005+rovellia.dullera.a11@gmail.com",
    "birthday": "1988-09-15",
    "mobile": "00000000068",
    "street": "Unit 68, Sample Street",
    "org": "Federation of Kalipunan ng Liping Pilipina (KALIPI) ng Brgy. 62M"
  },
  {
    "ref": "A12",
    "name": "Karen Inocencio",
    "first": "Karen",
    "last": "Inocencio",
    "middle": "",
    "email": "angel.lustre2005+karen.inocencio.a12@gmail.com",
    "birthday": "1989-10-16",
    "mobile": "00000000069",
    "street": "Unit 69, Sample Street",
    "org": "Federation of Kalipunan ng Liping Pilipina (KALIPI) ng Brgy. 48M"
  },
  {
    "ref": "A13",
    "name": "Maricel Bayanin",
    "first": "Maricel",
    "last": "Bayanin",
    "middle": "",
    "email": "angel.lustre2005+maricel.bayanin.a13@gmail.com",
    "birthday": "1990-11-17",
    "mobile": "00000000070",
    "street": "Unit 70, Sample Street",
    "org": "Federation of Kalipunan ng Liping Pilipina (KALIPI) ng Brgy. 42C"
  },
  {
    "ref": "A14",
    "name": "Lucia A. Alejo",
    "first": "Lucia",
    "last": "Alejo",
    "middle": "A.",
    "email": "angel.lustre2005+lucia.a.alejo.a14@gmail.com",
    "birthday": "1991-12-18",
    "mobile": "00000000071",
    "street": "Unit 71, Sample Street",
    "org": "Federation of Kalipunan ng Liping Pilipina (KALIPI) ng Brgy. 11"
  },
  {
    "ref": "A15",
    "name": "Nimfa L. Garcia",
    "first": "Nimfa",
    "last": "Garcia",
    "middle": "L.",
    "email": "angel.lustre2005+nimfa.l.garcia.a15@gmail.com",
    "birthday": "1992-01-19",
    "mobile": "00000000072",
    "street": "Unit 72, Sample Street",
    "org": "Federation of Kalipunan ng Liping Pilipina (KALIPI) ng Brgy. 48A"
  },
  {
    "ref": "A16",
    "name": "Florie-Ann C. Parel",
    "first": "Florie-Ann",
    "last": "Parel",
    "middle": "C.",
    "email": "angel.lustre2005+florie.ann.c.parel.a16@gmail.com",
    "birthday": "1993-02-20",
    "mobile": "00000000073",
    "street": "Unit 73, Sample Street",
    "org": "Federation of Kalipunan ng Liping Pilipina (KALIPI) ng Brgy. 53B"
  },
  {
    "ref": "A17",
    "name": "Evelyn C. Montero",
    "first": "Evelyn",
    "last": "Montero",
    "middle": "C.",
    "email": "angel.lustre2005+evelyn.c.montero.a17@gmail.com",
    "birthday": "1994-03-21",
    "mobile": "00000000074",
    "street": "Unit 74, Sample Street",
    "org": "Federation of Kalipunan ng Liping Pilipina (KALIPI) ng Brgy. 57"
  },
  {
    "ref": "A18",
    "name": "Alfie T. Austria",
    "first": "Alfie",
    "last": "Austria",
    "middle": "T.",
    "email": "angel.lustre2005+alfie.t.austria.a18@gmail.com",
    "birthday": "1995-04-22",
    "mobile": "00000000075",
    "street": "Unit 75, Sample Street",
    "org": "LGBT Pilipinas Cavite City Chapter Estrellas"
  },
  {
    "ref": "A19",
    "name": "Rolando Lacbu",
    "first": "Rolando",
    "last": "Lacbu",
    "middle": "",
    "email": "angel.lustre2005+rolando.lacbu.a19@gmail.com",
    "birthday": "1996-05-23",
    "mobile": "00000000076",
    "street": "Unit 76, Sample Street",
    "org": "Samahang Anak Dagat Fisherfolk"
  },
  {
    "ref": "A20",
    "name": "Josefina A. Tugay",
    "first": "Josefina",
    "last": "Tugay",
    "middle": "A.",
    "email": "angel.lustre2005+josefina.a.tugay.a20@gmail.com",
    "birthday": "1997-06-24",
    "mobile": "00000000077",
    "street": "Unit 77, Sample Street",
    "org": "Samahan ng Ulirang Ina/Mom C"
  },
  {
    "ref": "A21",
    "name": "Venancio L. Sandrino",
    "first": "Venancio",
    "last": "Sandrino",
    "middle": "L.",
    "email": "angel.lustre2005+venancio.l.sandrino.a21@gmail.com",
    "birthday": "1998-07-25",
    "mobile": "00000000078",
    "street": "Unit 78, Sample Street",
    "org": "Ciudad Cavite Riders Club"
  },
  {
    "ref": "A22",
    "name": "Rosemarie R. Basuil",
    "first": "Rosemarie",
    "last": "Basuil",
    "middle": "R.",
    "email": "angel.lustre2005+rosemarie.r.basuil.a22@gmail.com",
    "birthday": "1999-08-26",
    "mobile": "00000000079",
    "street": "Unit 79, Sample Street",
    "org": "SPTA - Porta Vaga Elementary School"
  },
  {
    "ref": "A23",
    "name": "Jefrey Deilo",
    "first": "Jefrey",
    "last": "Deilo",
    "middle": "",
    "email": "angel.lustre2005+jefrey.deilo.a23@gmail.com",
    "birthday": "1980-09-27",
    "mobile": "00000000080",
    "street": "Unit 80, Sample Street",
    "org": "United Fisherfolk of Brgy. 48 Inc"
  },
  {
    "ref": "A24",
    "name": "Sherry Lyn R. Enriquez",
    "first": "Sherry",
    "last": "Enriquez",
    "middle": "Lyn R.",
    "email": "angel.lustre2005+sherry.lyn.r.enriquez.a24@gmail.com",
    "birthday": "1981-10-01",
    "mobile": "00000000081",
    "street": "Unit 81, Sample Street",
    "org": "Circle of Chabacano Dreams"
  },
  {
    "ref": "A25",
    "name": "Fortunato M. Tumogdan, Jr.",
    "first": "Fortunato",
    "last": "Tumogdan",
    "middle": "M.",
    "email": "angel.lustre2005+fortunato.m.tumogdan.a25@gmail.com",
    "birthday": "1982-11-02",
    "mobile": "00000000082",
    "street": "Unit 82, Sample Street",
    "org": "United OFW of Cavite"
  },
  {
    "ref": "A26",
    "name": "Girlie Borrero",
    "first": "Girlie",
    "last": "Borrero",
    "middle": "",
    "email": "angel.lustre2005+girlie.borrero.a26@gmail.com",
    "birthday": "1983-12-03",
    "mobile": "00000000083",
    "street": "Unit 83, Sample Street",
    "org": "PARDSS FII"
  },
  {
    "ref": "A27",
    "name": "Rosemarie R. Basuil",
    "first": "Rosemarie",
    "last": "Basuil",
    "middle": "R.",
    "email": "angel.lustre2005+rosemarie.r.basuil.a27@gmail.com",
    "birthday": "1984-01-04",
    "mobile": "00000000084",
    "street": "Unit 84, Sample Street",
    "org": "Cavite City Government Employees Credit Cooperative"
  },
  {
    "ref": "A28",
    "name": "Ofelia B. Daguisin",
    "first": "Ofelia",
    "last": "Daguisin",
    "middle": "B.",
    "email": "angel.lustre2005+ofelia.b.daguisin.a28@gmail.com",
    "birthday": "1985-02-05",
    "mobile": "00000000085",
    "street": "Unit 85, Sample Street",
    "org": "Kabalikat Civicom Cavite City"
  },
  {
    "ref": "A29",
    "name": "RADM Genito Basilio",
    "first": "Genito",
    "last": "Basilio",
    "middle": "",
    "email": "angel.lustre2005+genito.basilio.a29@gmail.com",
    "birthday": "1986-03-06",
    "mobile": "00000000086",
    "street": "Unit 86, Sample Street",
    "org": "Demolay of the Philippines Emmanuel Baja Chapter No. 2"
  },
  {
    "ref": "A30",
    "name": "RADM Genito Basilio",
    "first": "Genito",
    "last": "Basilio",
    "middle": "",
    "email": "angel.lustre2005+genito.basilio.a30@gmail.com",
    "birthday": "1987-04-07",
    "mobile": "00000000087",
    "street": "Unit 87, Sample Street",
    "org": "Grand Lodge of the Philippines Free and Accepted Mason Cavite Masonic Lodge No. 2"
  },
  {
    "ref": "A31",
    "name": "Placeholder President A31",
    "first": "Placeholder",
    "last": "A31",
    "middle": "President",
    "email": "angel.lustre2005+placeholder.president.a31.a31@gmail.com",
    "birthday": "1988-05-08",
    "mobile": "00000000088",
    "street": "Unit 88, Sample Street",
    "org": "Fraternal Order of the Chevaliers, Inc. Cavite Mutiny of 1872 Mother Conclave No. 1"
  },
  {
    "ref": "A32",
    "name": "Curlie Newton",
    "first": "Curlie",
    "last": "Newton",
    "middle": "",
    "email": "angel.lustre2005+curlie.newton.a32@gmail.com",
    "birthday": "1989-06-09",
    "mobile": "00000000089",
    "street": "Unit 89, Sample Street",
    "org": "Solido Caviteño"
  },
  {
    "ref": "A33",
    "name": "Agustino Faustino",
    "first": "Agustino",
    "last": "Faustino",
    "middle": "",
    "email": "angel.lustre2005+agustino.faustino.a33@gmail.com",
    "birthday": "1990-07-10",
    "mobile": "00000000090",
    "street": "Unit 90, Sample Street",
    "org": "PLHIV Under Safe Haven"
  },
  {
    "ref": "A34",
    "name": "Marichel Mirasol",
    "first": "Marichel",
    "last": "Mirasol",
    "middle": "",
    "email": "angel.lustre2005+marichel.mirasol.a34@gmail.com",
    "birthday": "1991-08-11",
    "mobile": "00000000091",
    "street": "Unit 91, Sample Street",
    "org": "Sakalam Riders Club"
  },
  {
    "ref": "A35",
    "name": "Mario L. Bautista, Jr.",
    "first": "Mario",
    "last": "Bautista",
    "middle": "L.",
    "email": "angel.lustre2005+mario.l.bautista.a35@gmail.com",
    "birthday": "1992-09-12",
    "mobile": "00000000092",
    "street": "Unit 92, Sample Street",
    "org": "Samahang Mandaragat ng Quadra"
  },
  {
    "ref": "A36",
    "name": "Marilyn M. Garcia",
    "first": "Marilyn",
    "last": "Garcia",
    "middle": "M.",
    "email": "angel.lustre2005+marilyn.m.garcia.a36@gmail.com",
    "birthday": "1993-10-13",
    "mobile": "00000000093",
    "street": "Unit 93, Sample Street",
    "org": "Federation of Kalipunan ng Liping Pilipina (KALIPI) ng Brgy. 8"
  },
  {
    "ref": "A37",
    "name": "Rica Guevarra",
    "first": "Rica",
    "last": "Guevarra",
    "middle": "",
    "email": "angel.lustre2005+rica.guevarra.a37@gmail.com",
    "birthday": "1994-11-14",
    "mobile": "00000000094",
    "street": "Unit 94, Sample Street",
    "org": "Federation of Kalipunan ng Liping Pilipina (KALIPI) ng Brgy. 55"
  },
  {
    "ref": "A38",
    "name": "Eudora Althea Baladad",
    "first": "Eudora",
    "last": "Baladad",
    "middle": "Althea",
    "email": "angel.lustre2005+eudora.althea.baladad.a38@gmail.com",
    "birthday": "1995-12-15",
    "mobile": "00000000095",
    "street": "Unit 95, Sample Street",
    "org": "Reiyukai Philippines"
  },
  {
    "ref": "A39",
    "name": "Jeffrey G. Deilo",
    "first": "Jeffrey",
    "last": "Deilo",
    "middle": "G.",
    "email": "angel.lustre2005+jeffrey.g.deilo.a39@gmail.com",
    "birthday": "1996-01-16",
    "mobile": "00000000096",
    "street": "Unit 96, Sample Street",
    "org": "Samahang Mangingisdang Nagkakaisa ng Unlad ng Cavite City"
  },
  {
    "ref": "A40",
    "name": "Danilo Lisama",
    "first": "Danilo",
    "last": "Lisama",
    "middle": "",
    "email": "angel.lustre2005+danilo.lisama.a40@gmail.com",
    "birthday": "1997-02-17",
    "mobile": "00000000097",
    "street": "Unit 97, Sample Street",
    "org": "Samahan ng mga Mangingisda sa Cavite City (SAMACA)"
  },
  {
    "ref": "A41",
    "name": "Joseph Honra",
    "first": "Joseph",
    "last": "Honra",
    "middle": "",
    "email": "angel.lustre2005+joseph.honra.a41@gmail.com",
    "birthday": "1998-03-18",
    "mobile": "00000000098",
    "street": "Unit 98, Sample Street",
    "org": "Tau Gamma Phi Global Cavite City Grand Council Inc."
  },
  {
    "ref": "A42",
    "name": "Maricon Cheryl S. Gernale",
    "first": "Maricon",
    "last": "Gernale",
    "middle": "Cheryl S.",
    "email": "angel.lustre2005+maricon.cheryl.s.gernale.a42@gmail.com",
    "birthday": "1999-04-19",
    "mobile": "00000000099",
    "street": "Unit 99, Sample Street",
    "org": "D' Cavite Orient Pearl Organization Inc"
  },
  {
    "ref": "A43",
    "name": "Christian Zandrex N. Lapar",
    "first": "Christian",
    "last": "Lapar",
    "middle": "Zandrex N.",
    "email": "angel.lustre2005+christian.zandrex.n.lapar.a43@gmail.com",
    "birthday": "1980-05-20",
    "mobile": "00000000100",
    "street": "Unit 100, Sample Street",
    "org": "Kaya Natin Youth Cavite City"
  },
  {
    "ref": "A44",
    "name": "Charlie Brown",
    "first": "Charlie",
    "last": "Brown",
    "middle": "",
    "email": "angel.lustre2005+charlie.brown.a44@gmail.com",
    "birthday": "1981-06-21",
    "mobile": "00000000101",
    "street": "Unit 101, Sample Street",
    "org": "Liberal Youth Cavite City"
  }
]
def main():
    print("KAISA DEVELOPMENT ONLY - 101 test accounts. Do not run against production.")
    if input("Type DEMO to confirm: ").strip() != "DEMO":
        return
    key = getpass.getpass("Supabase legacy service_role key (input hidden): ").strip()
    if not key:
        raise SystemExit("Missing key.")
    password = getpass.getpass("Shared development account password (hidden): ")
    if len(password)<12 or password != getpass.getpass("Confirm password (hidden): "):
        raise SystemExit("Passwords must match and be at least 12 characters.")
    def call(path, method="GET", body=None, prefer=None):
        headers={"apikey":key, "Authorization":"Bearer "+key, "Content-Type":"application/json"}
        if prefer: headers["Prefer"]=prefer
        req=Request(URL+path,headers=headers,method=method,
                    data=json.dumps(body).encode() if body is not None else None)
        try:
            with urlopen(req,timeout=45) as response:
                raw=response.read()
                return json.loads(raw) if raw else None
        except HTTPError as exc:
            # Do not print secrets or server response bodies, which may contain personal details.
            raise RuntimeError(f"{method} {path.split('?')[0]} failed: HTTP {exc.code}") from None
    def rest(table, params=None):
        return call("/rest/v1/"+table+("?"+urlencode(params) if params else ""))
    def insert_missing(table, values, conflict):
        return call("/rest/v1/"+table+"?"+urlencode({"on_conflict":conflict}),
                    "POST",values,"resolution=ignore-duplicates,return=minimal")
    def exact(table, filters, fields):
        return rest(table, {**{k:"eq."+v for k,v in filters.items()},"select":fields})
    # Preflight: verify all imported test organizations; do not assign any non-demo org.
    orgs=rest("kaisa_organizations",{"select":"id,name,description,status","description":"like.CSO registry reference *"})
    orgmap={}
    for org in orgs:
        tag=org["description"].split(".",1)[0].split()[-1]
        if tag in orgmap: raise RuntimeError("Duplicate DEMO organization marker.")
        orgmap[tag]=org
    if len(orgmap)!=101 or set(orgmap)!={r["ref"] for r in DATA}:
        raise RuntimeError("Expected exactly 101 existing DEMO organization rows. Stop.")
    # Use official GoTrue administrative user API. Never write auth.users or auth.identities directly.
    users={}
    page=1
    while True:
        body=call("/auth/v1/admin/users?"+urlencode({"page":page,"per_page":100}))
        batch=body.get("users",[])
        for user in batch:
            if user.get("email"): users[user["email"].lower()]=user
        if len(batch)<100: break
        page+=1
    for d in DATA:
        old=users.get(d["email"].lower())
        if old and (old.get("app_metadata") or {}).get(MARKER)!=d["ref"]:
            raise RuntimeError("Email conflict with an account not created by this provisioner: "+d["ref"])
    credentials=Path.home()/"KAISA_PRESIDENT_ACCOUNTS_PRIVATE.csv"
    if credentials.exists():
        print("Existing private credentials file will be appended to, never overwritten.")
    else:
        fd=os.open(credentials,os.O_CREAT|os.O_EXCL|os.O_WRONLY,0o600)
        with os.fdopen(fd,"w",encoding="utf-8",newline="") as f:
            csv.writer(f).writerow(["source_ref","email"])
    print("Account email list (keep private):",credentials)
    successful=0
    for d in DATA:
        ref=d["ref"]
        org=orgmap[ref]
        try:
            old=users.get(d["email"].lower())
            metadata={"full_name":d["name"],"first_name":d["first"],
                      "middle_name":d["middle"],"last_name":d["last"]}
            if old:
                user=call("/auth/v1/admin/users/"+old["id"],"PUT",
                          {"password":password,"user_metadata":metadata})
            else:
                user=call("/auth/v1/admin/users","POST",{
                    "email":d["email"],"password":password,"email_confirm":True,
                    "app_metadata":{MARKER:ref},
                    "user_metadata":metadata
                })
                if not user.get("id"):
                    raise RuntimeError("User creation returned no ID.")
                with credentials.open("a",encoding="utf-8",newline="") as f:
                    csv.writer(f).writerow([ref,d["email"]])
                    f.flush()
                    os.fsync(f.fileno())
            uid=user["id"]
            profile={"user_id":uid,"full_name":d["name"],
                "first_name":d["first"],"middle_name":d["middle"],"last_name":d["last"],
                "birth_date":d["birthday"],"gender":"Prefer not to say","mobile_number":d["mobile"],
                "barangay":"Barangay 1","street_address":d["street"],"province":"Cavite",
                "city_municipality":"Cavite City","zip_code":"4100","interests":["Community volunteering"],
                "skills":["Community organizing"],"bio":"",
                "profile_completed":True}
            insert_missing("resident_profiles",profile,"user_id")
            if old:
                call("/rest/v1/resident_profiles?"+urlencode({"user_id":"eq."+uid}),"PATCH",
                     {"full_name":d["name"],"first_name":d["first"],"street_address":d["street"],"bio":""},"return=minimal")
            # The existing profile trigger deliberately preserves resident_tier. Do not disable it.
            # KAISA's canonical kaisa_is_tier2 checks kaisa_entitlements, not an identity document.
            stamp=datetime.now(timezone.utc).isoformat()
            ent=exact("kaisa_entitlements",{"user_id":uid},"tier,is_super_admin")
            if ent and ent[0]["is_super_admin"]:
                raise RuntimeError("Unexpected LGU super admin permission; stop.")
            if not ent:
                insert_missing("kaisa_entitlements",{"user_id":uid,"tier":2,"is_super_admin":False,
                    "approved_at":stamp},"user_id")
            elif ent[0]["tier"]!=2:
                call("/rest/v1/kaisa_entitlements?"+urlencode({"user_id":"eq."+uid,"is_super_admin":"is.false"}),
                    "PATCH",{"tier":2,"approved_at":stamp},"return=minimal")
            insert_missing("kaisa_organization_memberships",{"organization_id":org["id"],"user_id":uid,
                "role":"Admin","status":"approved","reviewed_at":stamp,
                "application_statement":"Development registry fixture; "+ref},"organization_id,user_id")
            insert_missing("kaisa_org_staff_designations",{"organization_id":org["id"],"user_id":uid,
                "designation":"President","updated_by":uid},"organization_id,user_id")
            if old:
                call("/rest/v1/kaisa_org_staff_designations?"+urlencode({"organization_id":"eq."+org["id"],"user_id":"eq."+uid}),
                     "PATCH",{"designation":"President"},"return=minimal")
            ent=exact("kaisa_entitlements",{"user_id":uid},"tier,is_super_admin")
            mem=exact("kaisa_organization_memberships",{"user_id":uid,"organization_id":org["id"]},"role,status")
            pro=exact("resident_profiles",{"user_id":uid},"profile_completed")
            if not (ent and ent[0]["tier"]==2 and not ent[0]["is_super_admin"] and
                    mem and mem[0]["role"]=="Admin" and mem[0]["status"]=="approved" and
                    pro and pro[0]["profile_completed"]):
                raise RuntimeError("Verification failed.")
            successful+=1
            print(f"{successful}/101 {ref}: account/profile/entitlement/membership verified. Org {org['status']}.")
        except Exception as exc:
            print(f"Stopped at {ref}: {exc}. Rerun after resolving the failure.",file=sys.stderr)
            print(f"Completed before stop: {successful}/101. Existing records preserved.",file=sys.stderr)
            raise SystemExit(1)
    print("Completed and verified:",successful,"/101. Sign-in still needs a real app test.")
    print("57 unpublished organizations remain restricted by existing authorization; do not override.")
    print("Keep the credential file private, rotate passwords before sharing, and retire these demo accounts before deployment.")

if __name__=="__main__":
    main()
