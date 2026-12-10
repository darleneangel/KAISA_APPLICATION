import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Runs in an isolate on native Flutter; web compute runs on the main thread.
Map<String, dynamic> _optimizeBranding(Map<String, dynamic> args) {
  final bytes = args['bytes'] as Uint8List;
  final decoder = img.findDecoderForData(bytes);
  final info = decoder?.startDecode(bytes);
  if (decoder == null || info == null) {
    throw const FormatException('Unsupported or damaged image. Export HEIC or SVG as JPG or PNG first.');
  }
  if (info.width * info.height > 40000000) {
    throw const FormatException('Image exceeds 40 megapixels. Choose a smaller image.');
  }
  final decoded = decoder.decodeFrame(0);
  if (decoded == null) throw const FormatException('Could not decode image.');
  var picture = img.bakeOrientation(decoded);
  final ratio = args['ratio'] as double?;
  if (ratio != null) {
    final w = min(picture.width, (picture.height * ratio).round()).clamp(1, picture.width).toInt();
    final h = min(picture.height, (picture.width / ratio).round()).clamp(1, picture.height).toInt();
    final x = ((picture.width-w) * (args['x'] as double? ?? .5)).round();
    final y = ((picture.height-h) * (args['y'] as double? ?? .5)).round();
    picture = img.copyCrop(picture, x:x,y:y,width:w,height:h);
  }
  final maxSide = args['kind'] == 'logo' ? 1024 : 1920;
  img.Image resize(img.Image im, int limit) {
    if (max(im.width, im.height) <= limit) return im;
    return im.width >= im.height ? img.copyResize(im,width:limit) : img.copyResize(im,height:limit);
  }
  picture = resize(picture,maxSide);
  // Fresh pixel-only image avoids carrying source EXIF metadata into public uploads.
  final clean = img.Image(width:picture.width,height:picture.height,numChannels:picture.hasAlpha ? 4 : 3);
  img.compositeImage(clean,picture,blend:img.BlendMode.direct);
  picture=clean;
  final alpha=picture.hasAlpha;
  const limit=2*1024*1024;
  for(var attempt=0;attempt<9;attempt++) {
    if(alpha) {
      final out=img.encodePng(picture,level:6);
      if(out.length<=limit) return {'bytes':out,'ext':'png','mime':'image/png'};
    } else {
      for(final quality in [88,75,60,45]) {
        final out=img.encodeJpg(picture,quality:quality);
        if(out.length<=limit) return {'bytes':out,'ext':'jpg','mime':'image/jpeg'};
      }
    }
    picture=resize(picture,max(1,(max(picture.width,picture.height)*.75).floor()));
  }
  throw const FormatException('Unable to optimize this image. Try a smaller source.');
}

class KaisaOrgProfilePage extends StatefulWidget {
  const KaisaOrgProfilePage({super.key});
  @override
  State<KaisaOrgProfilePage> createState() => _KaisaOrgProfilePageState();
}

class _KaisaOrgProfilePageState extends State<KaisaOrgProfilePage> {
  static const forest = Color(0xFF154E2E);
  final db = Supabase.instance.client;
  final fields = {for (final key in ['description','mission','vision','location','contact_email','website','office_hours']) key: TextEditingController()};
  final goals = <int>{};
  static const goalNames = ['No Poverty','Zero Hunger','Good Health and Well-being','Quality Education','Gender Equality','Clean Water and Sanitation','Affordable and Clean Energy','Decent Work and Economic Growth','Industry, Innovation and Infrastructure','Reduced Inequalities','Sustainable Cities and Communities','Responsible Consumption and Production','Climate Action','Life Below Water','Life on Land','Peace, Justice and Strong Institutions','Partnerships for the Goals'];
  String? id, error;
  Map<String,dynamic>? record;
  bool loading = false, saving = false, brandingBusy = false;
  int tab = 0, generation = 0;
  String brandingStage = '';
  void stage(String value) { if(mounted) setState(()=>brandingStage=value); }
  String value(String key) => fields[key]!.text.trim();
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = GoRouterState.of(context).uri.queryParameters['organizationId'];
    if (next != id) {
      id = next; record = null; error = null; saving = false; brandingBusy = false; generation++;
      loading = next != null && next.isNotEmpty;
      if (loading) Future.microtask(() { if (mounted && id == next) load(); });
    }
  }
  @override
  void dispose() { for (final c in fields.values) { c.dispose(); } super.dispose(); }
  void fill(dynamic raw) {
    record = Map<String,dynamic>.from(raw as Map);
    for (final key in fields.keys) { fields[key]!.text = '${record![key] ?? ''}'; }
    goals..clear()..addAll((record!['sdg_goals'] as List? ?? []).whereType<num>().map((n)=>n.toInt()).where((n)=>n>=1 && n<=17));
  }
  Future<void> load() async {
    final selected = id;
    if (selected == null || selected.isEmpty || saving || brandingBusy) return;
    final token = ++generation;
    setState(() { loading = true; error = null; record = null; });
    try {
      final result = await db.rpc('kaisa_org_admin_profile_get',params:{'p_organization_id':selected});
      if (mounted && token == generation) setState(()=>fill(result));
    } catch(e) { if(mounted && token==generation) setState(()=>error='Unable to load profile: $e'); }
    finally { if(mounted && token==generation) setState(()=>loading=false); }
  }
  Future<void> save() async {
    if (id==null || record==null || loading || saving || brandingBusy) return;
    final email=value('contact_email'), website=value('website');
    if(email.isNotEmpty && !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {setState(()=>error='Enter a valid public contact email.');return;}
    final uri=Uri.tryParse(website);
    if(website.isNotEmpty && (uri==null || uri.scheme!='https' || uri.host.isEmpty)) {setState(()=>error='Website must be an HTTPS URL.');return;}
    final token= generation;
    setState(() { saving=true; error=null; });
    try {
      final result=await db.rpc('kaisa_org_admin_profile_update_v2',params:{'p_organization_id':id,'p_description':value('description'),'p_mission':value('mission'),'p_location':value('location'),'p_contact_email':email,'p_vision':value('vision'),'p_website':website,'p_office_hours':value('office_hours'),'p_sdg_goals':goals.toList()..sort()});
      if(!mounted || token!=generation)return;
      setState(()=>fill(result));
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Public organization profile saved.')));
    } catch(e) {if(mounted && token==generation)setState(()=>error='Unable to save profile: $e');}
    finally {if(mounted && token==generation)setState(()=>saving=false);}
  }
  List<String> get gallery => (record?['gallery_images'] as List? ?? []).whereType<String>().toList();
  Future<void> changeImage(String kind, {String? reference, bool remove = false}) async {
    final selected = id;
    if (selected == null || record == null || loading || saving || brandingBusy) return;
    final token = generation;
    setState(() { brandingBusy = true; error = null; });
    try {
      String? path;
      if (remove) {
        final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: const Text('Remove public image?'),
          content: const Text('This removes the image from the profile, not from Storage. Existing public links may still work.'),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx,false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx,true), child: const Text('Remove'))],
        ));
        if (yes != true || !mounted || token != generation) return;
      } else {
        stage('Choose an image…');
        final file = await FilePicker.pickFile(type: FileType.custom,
          allowedExtensions: ['jpg','jpeg','png','webp','gif','bmp','tif','tiff']);
        if(file==null || !mounted || token!=generation) return;
        const maxSource=25*1024*1024;
        final size=await file.length();
        if(!mounted || token!=generation) return;
        if(size!=null && size>maxSource) throw const FormatException('Original image must be 25 MB or smaller.');
        final original=await file.readAsBytes();
        if(!mounted || token!=generation) return;
        if(original.isEmpty || original.length>maxSource) throw const FormatException('Choose a non-empty image up to 25 MB.');
        stage('Optimizing image…');
        final optimized=await compute(_optimizeBranding, <String,dynamic>{'bytes':original,'kind':kind});
        if(!mounted || token!=generation) return;
        final selection=await previewImage(optimized['bytes'] as Uint8List,kind);
        if(selection==null || !mounted || token!=generation) return;
        var output=optimized;
        if(selection['ratio']!=null) {
          stage('Applying crop…');
          output=await compute(_optimizeBranding,<String,dynamic>{'bytes':original,'kind':kind,...selection});
        }
        if(!mounted || token!=generation) return;
        final bytes=output['bytes'] as Uint8List;
        final extension=output['ext'] as String;
        final mime=output['mime'] as String;
        stage('Uploading image…');
        final random = Random.secure();
        final unique = List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
        path = '$selected/$kind/$unique.$extension';
        await db.storage.from('kaisa-org-branding').uploadBinary(path, bytes, fileOptions: FileOptions(contentType: mime, upsert: false));
        if (!mounted || token != generation) return;
      }
      stage('Saving public profile image…');
      final raw = await db.rpc('kaisa_org_change_branding', params: {'p_organization_id':selected,'p_kind':kind,'p_action':remove?'remove':'add','p_path':path,'p_reference':reference});
      if (!mounted || token != generation) return;
      final updated = Map<String,dynamic>.from(raw as Map);
      // Do not overwrite unsaved text or SDG changes.
      setState(() { for (final key in ['logo_image','cover_image','gallery_images']) { record![key] = updated[key]; } });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(remove?'Image removed from profile.':'Public image saved.')));
    } catch(e) {
      if(mounted && token==generation) {
        final message='Unable to update branding: $e';
        setState(()=>error=message);
        debugPrint(message);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(message),backgroundColor:Colors.red.shade700,duration:const Duration(seconds:8)));
      }
    }
    finally { if(mounted && token==generation) setState(() {brandingBusy=false;brandingStage='';}); }
  }
  Future<Map<String,dynamic>?> previewImage(Uint8List bytes,String kind) async {
    bool crop=false;
    double x=.5,y=.5;
    final ratio=kind=='logo'?1.0:kind=='cover'?3.0:4/3;
    return showDialog<Map<String,dynamic>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
      title:const Text('Preview image'),
      content:SizedBox(width:480,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        Center(child:ConstrainedBox(constraints:const BoxConstraints(maxHeight:240,maxWidth:420),child:crop
          ? AspectRatio(aspectRatio:ratio,child:ClipRect(child:Image.memory(bytes,fit:BoxFit.cover,alignment:Alignment(x*2-1,y*2-1))))
          : Image.memory(bytes,fit:BoxFit.contain))),
        SwitchListTile(title:Text(kind=='logo'?'Square crop':kind=='cover'?'Wide crop (3:1)':'Landscape crop (4:3)'),value:crop,onChanged:(v)=>update(()=>crop=v)),
        if(crop)...[const Text('Horizontal position'),Slider(value:x,onChanged:(v)=>update(()=>x=v)),const Text('Vertical position'),Slider(value:y,onChanged:(v)=>update(()=>y=v))],
        Text('Optimized preview: ${(bytes.length/1024).round()} KB. Saving makes the image public.'),
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton.icon(onPressed:()=>Navigator.pop(ctx,{'ratio':crop?ratio:null,'x':x,'y':y}),icon:const Icon(Icons.cloud_upload_outlined),label:const Text('Upload image'))],
    )));
  }
  Widget brandingTile(String title,String kind,String? source) {
    final actions=Wrap(spacing:8,runSpacing:8,children:[
      OutlinedButton.icon(onPressed:brandingBusy||saving?null:()=>changeImage(kind,reference:source),icon:const Icon(Icons.upload_outlined),label:Text(source==null||source.isEmpty?'Upload':'Replace')),
      if(source!=null&&source.isNotEmpty) TextButton.icon(onPressed:brandingBusy||saving?null:()=>changeImage(kind,reference:source,remove:true),icon:const Icon(Icons.delete_outline),label:const Text('Remove')),
    ]);
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(title,style:const TextStyle(fontWeight:FontWeight.bold,color:forest)),const SizedBox(height:8),
      if(kind=='logo') Wrap(spacing:18,runSpacing:12,crossAxisAlignment:WrapCrossAlignment.center,children:[
        ClipRRect(borderRadius:BorderRadius.circular(12),child:SizedBox(width:112,height:112,child:image(source,Icons.image_outlined,fit:BoxFit.contain))),
        Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[const Text('Square logo recommended'),const SizedBox(height:8),actions]),
      ]) else ...[
        ClipRRect(borderRadius:BorderRadius.circular(12),child:ConstrainedBox(constraints:const BoxConstraints(maxHeight:280),child:AspectRatio(aspectRatio:3,child:image(source,Icons.image_outlined)))),
        const SizedBox(height:8),actions,
      ],const SizedBox(height:20),
    ]);
  }
  Widget field(String key,String label,int limit,{int lines=1}) => Padding(padding:const EdgeInsets.only(bottom:12),child:TextField(controller:fields[key],enabled:!saving,maxLines:lines,maxLength:limit,decoration:InputDecoration(labelText:label,border:const OutlineInputBorder())));
  Widget image(String? source,IconData icon,{BoxFit fit=BoxFit.cover}) {
    Widget fallback()=>ColoredBox(color:const Color(0xFFE7F2EC),child:Center(child:Icon(icon,color:forest,size:40)));
    if(source==null || source.isEmpty)return fallback();
    if(RegExp(r'^assets/images/cavite/[a-zA-Z0-9_\-.]+$').hasMatch(source))return Image.asset(source,fit:fit,errorBuilder:(_,__,___)=>fallback());
    final uri=Uri.tryParse(source);
    if(uri?.scheme!='https'||uri!.host.isEmpty)return fallback();
    return Image.network(source,fit:fit,errorBuilder:(_,__,___)=>const ColoredBox(color:Color(0xFFE7F2EC),child:Center(child:Text('Image unavailable',textAlign:TextAlign.center))));
  }
  @override
  Widget build(BuildContext context) {
    if(id==null || id!.isEmpty)return const Center(child:Text('Choose an organization first.'));
    return Material(color:const Color(0xFFF5F8F4),child:ListView(padding:const EdgeInsets.all(24),children:[
      const Text('KAISA / ORGANIZATION ADMINISTRATION',style:TextStyle(color:forest,fontSize:12,fontWeight:FontWeight.w600)),
      const SizedBox(height:8),const Text('Organization Profile',style:TextStyle(color:forest,fontSize:28,fontWeight:FontWeight.bold)),
      const Text('Manage the information residents see. Official registration remains with Community Affairs.'),
      const SizedBox(height:16),if(loading)const LinearProgressIndicator(),
      if(error!=null) Padding(padding:const EdgeInsets.symmetric(vertical:12),child:Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error))),
      if(record==null && !loading)OutlinedButton(onPressed:load,child:const Text('Retry')),
      if(record!=null)...[
        ClipRRect(borderRadius:BorderRadius.circular(12),child:SizedBox(height:150,child:image(record!['cover_image'] as String?,Icons.groups_outlined))),
        Card(child:ListTile(leading:CircleAvatar(child:ClipOval(child:SizedBox(width:40,height:40,child:image(record!['logo_image'] as String?,Icons.groups)))),title:Text('${record!['name']}'),subtitle:Text('${record!['category']} · ${record!['status']} · Official record'))),
        const SizedBox(height:12),Wrap(spacing:8,runSpacing:8,children:[for(final entry in ['General','Contact','SDG Alignment','Branding','Public Preview'].indexed)ChoiceChip(label:Text(entry.$2),selected:tab==entry.$1,onSelected:(_)=>setState(()=>tab=entry.$1))]),
        const SizedBox(height:12),Card(child:Padding(padding:const EdgeInsets.all(20),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          if(tab==0)...[field('description','About the organization',2000,lines:4),field('mission','Public mission',2000,lines:3),field('vision','Vision',2000,lines:3)],
          if(tab==1)...[const Text('These details are public. Do not enter private representative information.'),const SizedBox(height:12),field('contact_email','Public contact email',254),field('location','Public office location',250),field('office_hours','Office hours',300),field('website','Website (HTTPS)',2048)],
          if(tab==2)...[for(var i=0;i<goalNames.length;i++)CheckboxListTile(contentPadding:EdgeInsets.zero,title:Text('${i+1}. ${goalNames[i]}'),value:goals.contains(i+1),onChanged:saving?null:(v)=>setState(()=>v==true?goals.add(i+1):goals.remove(i+1)))],
          if(tab==3)...[
            const Text('Public branding',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold,color:forest)),
            const Text('JPG, PNG, WebP, GIF, BMP or TIFF · Original files up to 25 MB. Automatically optimized for upload. GIFs become still images. Images are public; never upload identity documents.'),
            const SizedBox(height:12), if(brandingBusy)...[const LinearProgressIndicator(),const SizedBox(height:8),Text(brandingStage)],
            if(error!=null) Padding(padding:const EdgeInsets.only(bottom:12),child:Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error))),
            brandingTile('Organization logo','logo',record!['logo_image'] as String?),
            brandingTile('Cover photograph','cover',record!['cover_image'] as String?),
            Text('Photo gallery (${gallery.length}/6)',style:const TextStyle(fontWeight:FontWeight.bold,color:forest)),
            const SizedBox(height:12),
            Wrap(spacing:12,runSpacing:12,children:[for(final source in gallery) SizedBox(width:160,child:Column(children:[ClipRRect(borderRadius:BorderRadius.circular(8),child:SizedBox(height:110,width:160,child:image(source,Icons.photo_outlined))),TextButton.icon(onPressed:brandingBusy||saving?null:()=>changeImage('gallery',reference:source,remove:true),icon:const Icon(Icons.delete_outline),label:const Text('Remove'))]))]),
            const SizedBox(height:12),
            OutlinedButton.icon(onPressed:brandingBusy||saving||gallery.length>=6?null:()=>changeImage('gallery'),icon:const Icon(Icons.add_photo_alternate_outlined),label:const Text('Add gallery image')),
          ],
          if(tab==4)...[const Text('Unsaved public preview',style:TextStyle(fontWeight:FontWeight.bold,color:forest)),const SizedBox(height:12),for(final key in fields.keys)Padding(padding:const EdgeInsets.only(bottom:12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(key.replaceAll('_',' '),style:const TextStyle(fontWeight:FontWeight.bold)),Text(value(key).isEmpty?'Not provided':value(key))])),Text('SDGs: ${goals.isEmpty?'None selected':(goals.toList()..sort()).join(', ')}')],
          const SizedBox(height:12),Align(alignment:Alignment.centerRight,child:FilledButton.icon(onPressed:saving||loading||brandingBusy?null:save,icon:const Icon(Icons.save_outlined),label:Text(saving?'Saving…':'Save public profile')))
        ])))
      ]
    ]));
  }
}
