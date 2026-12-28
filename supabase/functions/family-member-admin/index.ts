import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.49.1";
const cors = { "Access-Control-Allow-Origin":"*", "Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type", "Access-Control-Allow-Methods":"POST, OPTIONS" };
const json=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,"Content-Type":"application/json"}});
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return json({error:"Method not allowed"},405);
 const url=Deno.env.get("SUPABASE_URL"),anon=Deno.env.get("SUPABASE_ANON_KEY"),service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
 if(!url||!anon||!service)return json({error:"Server configuration missing"},500);
 const authHeader=req.headers.get("Authorization");if(!authHeader)return json({error:"Unauthorized"},401);
 const caller=createClient(url,anon,{global:{headers:{Authorization:authHeader}}});
 const {data:{user},error:authError}=await caller.auth.getUser();if(authError||!user)return json({error:"Unauthorized"},401);
 const admin=createClient(url,service,{auth:{autoRefreshToken:false,persistSession:false}});
 const {data:profile,error:profileError}=await admin.from("profiles").select("role,status").eq("id",user.id).maybeSingle();
 if(profileError||profile?.role!=="admin"||profile?.status!=="approved")return json({error:"Admin access required"},403);
 let body:{action?:string;email?:string;display_name?:string;avatar_id?:number;member_id?:string;pin?:string;role?:string};
 try{body=await req.json()}catch{return json({error:"Invalid JSON"},400)}
 if(body.action==="invite"){
  const email=(body.email||"").trim().toLowerCase(),display_name=(body.display_name||"").trim(),avatar_id=Number.isInteger(body.avatar_id)?body.avatar_id!:0;
  if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))return json({error:"Укажи корректный email."},400);
  if(display_name.length<2||display_name.length>24)return json({error:"Имя должно содержать от 2 до 24 символов."},400);
  if(avatar_id<0||avatar_id>28)return json({error:"Некорректный номер аватара."},400);
  const {data:invited,error}=await admin.auth.admin.inviteUserByEmail(email,{data:{display_name,avatar_id},redirectTo:"https://nnfantom2.github.io/family-karma/"});
  if(error)return json({error:error.message},400);
  return json({ok:true,invited_user_id:invited.user?.id,email});
 }
 if(body.action==="set_role"){
  const member_id=body.member_id||"",role=body.role||"";
  if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(member_id))return json({error:"Некорректный участник."},400);
  if(!["member","moderator"].includes(role))return json({error:"Можно назначить только участника или модератора."},400);
  if(member_id===user.id)return json({error:"Нельзя менять собственную роль администратора."},403);
  const {data:target,error:targetError}=await admin.from("profiles").select("id,role,status,display_name").eq("id",member_id).maybeSingle();
  if(targetError||!target)return json({error:"Участник не найден."},404);
  if(target.role==="admin")return json({error:"Нельзя менять роль другого администратора."},403);
  if(target.status!=="approved")return json({error:"Назначать модераторов можно только участникам с одобренным доступом."},400);
  const {error}=await admin.from("profiles").update({role}).eq("id",member_id);
  if(error)return json({error:error.message},400);
  return json({ok:true,updated_user_id:member_id,role,display_name:target.display_name});
 }
 if(body.action==="reset_pin"){
  const member_id=body.member_id||"",pin=body.pin||"";
  if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(member_id))return json({error:"Некорректный участник."},400);
  if(!/^[0-9]{6}$/.test(pin))return json({error:"PIN должен состоять ровно из 6 цифр."},400);
  if(member_id===user.id)return json({error:"Для администратора сброс PIN здесь недоступен."},403);
  const {data:target,error:targetError}=await admin.from("profiles").select("id,role").eq("id",member_id).maybeSingle();
  if(targetError||!target)return json({error:"Участник не найден."},404);
  if(target.role==="admin")return json({error:"Сброс PIN другого администратора запрещён."},403);
  const {error}=await admin.auth.admin.updateUserById(member_id,{password:pin});
  if(error)return json({error:error.message},400);
  return json({ok:true,updated_user_id:member_id});
 }
 if(body.action==="delete"){
  const member_id=body.member_id||"";
  if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(member_id))return json({error:"Некорректный участник."},400);
  if(member_id===user.id)return json({error:"Нельзя удалить собственный аккаунт администратора."},400);
  const {data:target,error:targetError}=await admin.from("profiles").select("id,role").eq("id",member_id).maybeSingle();
  if(targetError||!target)return json({error:"Участник не найден."},404);
  if(target.role==="admin")return json({error:"Удаление другого администратора запрещено."},403);
  const {error}=await admin.auth.admin.deleteUser(member_id);if(error)return json({error:error.message},400);
  return json({ok:true,deleted_user_id:member_id});
 }
 return json({error:"Unknown action"},400);
});