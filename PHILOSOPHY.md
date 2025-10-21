# Infinibay Philosophy

## Personas

Persona 1: Geek
I'm a 30 years old man geek. I linke tinkering with things, but I don't like wasting time fixing untable things.

Persona 2: Bussiness owner
I'm a 50 years old man, father of 2 kids. I need a solution that helps me with y IT stuff, that can easily and afortable price, can manage without complex UIs my machines of my employees.

## Objective

Build a simple and intuitive VDI solution for home and bussiness. We want to simplify uncesesary process and guide the user in complex onces. We don't want to cap the possibilities of the solution, but help the user on any way possible to understand how to make it work, without entering on technical details when not needed.

## Infinibay vs Competitors

VMware, proxmos or RHEL are amazing solutions, but for big corporations. They are not simple and they do not try to be simple. If use car teminology, they are manual shift engines, and we try to be an automatic shift one. We focuse on what the user wants, not what are the possibilities. We do not building a solution for a problem that does not exist. They have different clients than us, their clients have big datacenters, ours has one or two servers, their have big IT department, ours do not, their clients want to know and controll everything, ours just wants to use their pcs and make sure that the employees or family members do not have problems with their VMs.

## Aproach

To be able to acomplish such a big task, UI and UX are critical. We need to simplify process, remove unesesary things, like for instance, when creating a Windows 11 VM, using proxmos or other solutions, let you to create the VM without TPM 2.0, or without network card, but that makes no sence because Windows 11 will not work. We do not let the user chose that, it's an obvious thing to do and our clients may not know what TPM 2.0 is and why is needed, they just want a VM with W11.

Based on that mindset, we can enumerate some of our technics to help the user in the process:
* Simplify unnecesary or complex process. Like removing obvious things or guide the user when removing is not possible
* Usage of wizards. Some complex process may be a bit long, so we guide the user, step by step on choosing each option.
* Friendly terminology. This does not means hide technical jargon, but explaining them to the user. DO NOT THREAT THE USER AS STUPID PERSON, provide help tooltips or similar solutions.
* Clearly visible configuration. Alternatives has so many options, that some of them are behind 4 or 5 clicks, making impossible to find them out.
* Think about the client concern, not what they ask for. User are not the best onces to tell what to implement. Something that may be obvious for one client may be really hard to understand to another. We need to listen the concerns, not the proposals of the clients. We need to think about the core problem.